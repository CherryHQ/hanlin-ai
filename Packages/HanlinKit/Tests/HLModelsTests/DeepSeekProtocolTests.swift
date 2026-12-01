import Foundation
import Testing
import HLModels

@Test func deepSeekDirectoryControlsAllThreeWireFormats() throws {
    let url = try #require(URL(string: "https://api.deepseek.com/v1/chat/completions"))
    let directory = try ProviderModelDirectory(company: "DEEPSEEK", format: .anthropic, endpoint: url.absoluteString)
    let list = try directory.request(page: directory.url, key: "fixture")
    #expect(list.url?.path == "/models")
    #expect(list.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    #expect(list.value(forHTTPHeaderField: "x-api-key") == nil)
    let rows = try directory.decode(Data(#"{"data":[{"id":"future-model","name":"Future","context_window":8000,"max_output_tokens":3200,"input_modalities":["text","image"],"output_modalities":["text"],"effort":{"supported_levels":["low","high","max"],"default_level":"high"}},{"id":"unknown"}]}"#.utf8), page: directory.url).models
    #expect(rows.map(\.id) == ["future-model", "unknown"])
    let row = rows[0]
    #expect(row.contextWindow == 8000 && row.reportedMaxOutput == 3200 && row.name == "Future")
    #expect(row.reasoning == true && row.reasoningControl == true && row.inputs == ["text", "image"])
    #expect(rows[1].reportedEfforts == nil && rows[1].reasoningControl == nil)
    let store = ModelCatalogStore(bundled: nil, cache: FileManager.default.temporaryDirectory.appending(component: UUID().uuidString))
    store.recordDirectory(rows, company: "DEEPSEEK", endpoint: url, key: "fixture")
    let profile = ProviderProfile(company: "DEEPSEEK", model: row.id, reported: row, catalog: store)
    let messages = [["role": "user", "content": "hello"]]
    for level in 0...3 {
        let expected: String? = [nil, "low", "high", "max"][level]
        var chat: [String: Any] = [:]
        profile.applyReasoningLength(to: &chat, thinkingLength: level)
        #expect(chat["reasoning_effort"] as? String == expected)
        for thinking in [false, true] {
            let responses = try OpenAIResponses.request(endpoint: url, key: "fixture", model: row.id, messages: messages, tools: [], maxTokens: 9999, temperature: 0, topP: 0, reasoning: thinking, effort: level, company: "DEEPSEEK", catalog: store)
            let messagesRequest = try AnthropicMessages.request(endpoint: url, key: "fixture", model: row.id, messages: messages, tools: [], maxTokens: 9999, temperature: 0, topP: 0, thinking: thinking, effort: level, company: "DEEPSEEK", catalog: store)
            #expect(responses.url?.path == "/responses" && messagesRequest.url?.path == "/anthropic/v1/messages")
            let r = try jsonBody(responses)
            let a = try jsonBody(messagesRequest)
            #expect(r["max_output_tokens"] as? Int == 3200 && a["max_tokens"] as? Int == 3200)
            #expect(r["store"] == nil && r["include"] == nil && (r["reasoning"] as? [String: String])?["effort"] == (thinking ? expected : "none"))
            #expect((a["thinking"] as? [String: String])?["type"] == (thinking ? "enabled" : "disabled"))
            #expect((a["output_config"] as? [String: String])?["effort"] == (thinking ? expected : nil))
        }
    }
}

@Test func deepSeekResponsesStreamsAndReplaysNativeReasoning() throws {
    var stream = ModelWireStream(format: .responses)
    let event = try stream.consume(["type": "response.reasoning_text.delta", "delta": "reasoning fixture"])
    #expect(event?.delta["reasoning_content"] as? String == "reasoning fixture")
    let reasoning: [String: Any] = ["type": "reasoning", "content": [["type": "reasoning_text", "text": "reasoning fixture"]]]
    let answer: [String: Any] = ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": "answer"]]]
    _ = try stream.consume(["type": "response.completed", "response": ["output": [reasoning, answer]]])
    let history = try stream.replayMessages()
    let request = try OpenAIResponses.request(endpoint: URL(string:"https://proxy.example/api/v1/chat/completions")!, key:"fixture", model:"future-model", messages: history + [["role":"user","content":"next"]], tools: [], maxTokens: 0, temperature: 0, topP: 0, reasoning: true, effort: 0, company: "DEEPSEEK")
    #expect(request.url?.path == "/api/v1/responses")
    let body = try jsonBody(request)
    let input = try #require(body["input"] as? [[String: Any]])
    #expect((input.first?["content"] as? [[String:String]])?.first?["text"] == "reasoning fixture")
}

private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
}
