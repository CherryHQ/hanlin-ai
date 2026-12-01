import Foundation
import Testing
import HLModels

@Test func geminiReplaysSignedCallsInOriginalOrder() throws {
    var stream = ModelWireStream(format: .gemini, captureReplay: true)
    let parts: [[String: Any]] = [
        ["thought": true, "text": "thinking"],
        ["thoughtSignature": "opaque+/==", "functionCall": ["name": "lookup", "args": ["x": 1], "id": "provider-A"]],
        ["functionCall": ["name": "lookup", "args": ["x": 2]]]
    ]
    let started = try stream.consume(["candidates": [["content": ["role": "model", "parts": parts]]]])
    #expect(started?.delta["reasoning_content"] as? String == "thinking")
    #expect(started?.delta["tool_calls"] == nil)
    let ended = try #require(try stream.consume(["candidates": [["finishReason": "STOP"]]]))
    let fragments = try #require(ended.delta["tool_calls"] as? [[String: Any]])
    var calls = StreamedToolCalls()
    for f in fragments { _ = try calls.append(f) }
    let results = try calls.completed(allowed: ["lookup"]).map { ModelWireStream.ToolResult(call: $0, output: "value", isError: $0.id == fragments.first?["id"] as? String) }
    let messages = try [["role": "user", "content": "query"]] + stream.replayMessages(results: results)
    let request = try GeminiContent.request(endpoint: #require(URL(string: "https://example.org/v1beta/openai/chat/completions")),
        key: "fixture", model: "gemini-test", messages: messages, tools: [], maxTokens: 1024, temperature: 0, topP: 0, thinking: true, effort: 1)
    #expect(request.url?.path == "/v1beta/models/gemini-test:streamGenerateContent")
    #expect(request.url?.query == "alt=sse")
    #expect(request.value(forHTTPHeaderField: "x-goog-api-key") == "fixture")
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    let replay = try #require(body["contents"] as? [[String: Any]])
    let signed = try #require(replay[1]["parts"] as? [[String: Any]])
    #expect(signed[1]["thoughtSignature"] as? String == "opaque+/==")
    let replies = try #require(replay[2]["parts"] as? [[String: Any]])
    #expect((replies[0]["functionResponse"] as? [String: Any])?["id"] as? String == "provider-A")
    #expect((replies[1]["functionResponse"] as? [String: Any])?["id"] == nil)
    let failedResponse = try #require(replies[0]["functionResponse"] as? [String: Any])
    #expect(failedResponse["response"] as? [String: String] == ["error": "value"])
}

@Test func geminiRejectsBlockedPromptsAndDoesNotRunTruncatedCalls() throws {
    var stream = GeminiContentStream()
    #expect(throws: GeminiContent.Failure.self) {
        try stream.consume(["promptFeedback": ["blockReason": "SAFETY"]])
    }
    let candidate: [String: Any] = ["content": ["parts": [["functionCall": ["name": "lookup"]]]], "finishReason": "MAX_TOKENS"]
    let result = try stream.consume(["candidates": [candidate]])
    #expect(result?.finish == "length")
    #expect(result?.delta["tool_calls"] == nil)
}

@Test func malformedGeminiFunctionNeverBecomesACompletedReplay() throws {
    for call: [String: Any] in [["args": [:]], ["name": "lookup", "args": "broken"]] {
        var decoder = ModelWireStream(format: .gemini, captureReplay: true)
        #expect(throws: GeminiContent.Failure.self) {
            try decoder.consume(["candidates": [["content": ["parts": [["functionCall": call]]], "finishReason": "STOP"]]])
        }
        #expect(!decoder.completed)
    }
}
