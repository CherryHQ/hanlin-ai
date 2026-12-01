import Foundation
import Testing
import HLModels

@Test func responsesReplayOpaqueReasoningAndMatchedToolOutputs() throws {
    let items: [[String: Any]] = [
        ["type": "reasoning", "id": "rs_1", "encrypted_content": "opaque+/==", "summary": []],
        ["type": "function_call", "id": "fc_1", "call_id": "call_A", "name": "lookup", "arguments": "{\"q\":1}"],
        ["type": "function_call", "id": "fc_2", "call_id": "call_B", "name": "lookup", "arguments": "{\"q\":2}"]
    ]
    var stream = ModelWireStream(format: .responses, captureReplay: true)
    #expect(try stream.consume(["type": "response.output_text.delta", "delta": "准备"])?.delta["content"] as? String == "准备")
    let event = try #require(try stream.consume(["type": "response.completed", "response": ["output": items]]))
    #expect(event.finish == "tool_calls")
    let fragments = try #require(event.delta["tool_calls"] as? [[String: Any]])
    var calls = StreamedToolCalls()
    for fragment in fragments { _ = try calls.append(fragment) }
    let results = try calls.completed(allowed: ["lookup"]).map { ModelWireStream.ToolResult(call: $0, output: $0.arguments) }
    let input = try [["role": "user", "content": "查询"]] + stream.replayMessages(results: results)
    let request = try OpenAIResponses.request(endpoint: #require(URL(string: "https://example.org/proxy/v1/chat/completions")),
        key: "fixture", model: "test", messages: input,
        tools: [["type": "function", "function": ["name": "lookup", "parameters": ["type": "object"]]]],
        maxTokens: 1000, temperature: 0, topP: 0, reasoning: true, effort: 2)
    #expect(request.url?.path == "/proxy/v1/responses")
    let bytes = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(body["store"] as? Bool == false)
    #expect(body["include"] as? [String] == ["reasoning.encrypted_content"])
    let replay = try #require(body["input"] as? [[String: Any]])
    #expect(replay[1]["encrypted_content"] as? String == "opaque+/==")
    #expect(replay[4]["call_id"] as? String == "call_A")
    #expect(replay[5]["call_id"] as? String == "call_B")
    let tools = try #require(body["tools"] as? [[String: Any]])
    #expect(tools[0]["name"] as? String == "lookup")
}

@Test func partialResponseDoesNotDispatchTool() throws {
    var stream = OpenAIResponseStream()
    let partial = try stream.consume(["type": "response.function_call_arguments.delta", "delta": "{}"])
    #expect(partial == nil)
    #expect(!stream.completed)
    let event = try stream.consume(["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]])
    #expect(event?.finish == "length")
    #expect(event?.delta["tool_calls"] == nil)
}

@Test func responsesSurfacesProviderErrors() {
    var stream = OpenAIResponseStream()
    #expect(throws: OpenAIResponses.Failure.self) {
        try stream.consume(["type": "response.failed", "response": ["error": ["message": "model unavailable"]]])
    }
}
