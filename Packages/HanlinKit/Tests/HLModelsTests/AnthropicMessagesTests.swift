import Foundation
import Testing
import HLModels

@Test func signedThinkingAndParallelToolsSurviveRoundTrip() throws {
    var stream = ModelWireStream(format: .anthropic, captureReplay: true)
    var calls = StreamedToolCalls()
    func push(_ event: [String: Any]) throws {
        let decoded = try stream.consume(event)
        for call in decoded?.delta["tool_calls"] as? [[String: Any]] ?? [] { _ = try calls.append(call) }
    }
    try push(["type": "content_block_start", "index": 0, "content_block": ["type": "thinking", "thinking": "", "signature": ""]])
    for (kind, value) in [("thinking", "检索"), ("signature", "signed"), ("signature", "-part")] {
        try push(["type": "content_block_delta", "index": 0, "delta": ["type": kind + "_delta", kind: value]])
    }
    try push(["type": "content_block_stop", "index": 0])
    for index in 1...2 {
        try push(["type": "content_block_start", "index": index, "content_block": ["type": "tool_use", "id": "id_\(index)", "name": "search", "input": [:]]])
        try push(["type": "content_block_delta", "index": index, "delta": ["type": "input_json_delta", "partial_json": "{\"q\":"]])
        try push(["type": "content_block_delta", "index": index, "delta": ["type": "input_json_delta", "partial_json": "\"term\"}"]])
        try push(["type": "content_block_stop", "index": index])
    }
    try push(["type": "message_delta", "delta": ["stop_reason": "tool_use"]])
    #expect(!stream.completed)
    #expect(try stream.consume(["type": "message_stop"])?.finish == "tool_calls")
    let results = (1...2).map { ["type": "tool_result", "tool_use_id": "id_\($0)", "content": "result \($0)"] }
    let outputs = try calls.completed(allowed: ["search"]).enumerated().map { index, call in
        ModelWireStream.ToolResult(call: call, output: "result \(index + 1)")
    }
    let messages = try [["role": "system", "content": "instructions"], ["role": "user", "content": "query"]] + stream.replayMessages(results: outputs)
    let request = try AnthropicMessages.request(endpoint: #require(URL(string: "https://example.org/v1/chat/completions")),
        key: "fixture", model: "claude-sonnet-4-6", messages: messages, tools: [], maxTokens: 4096, temperature: 0, topP: 0, thinking: true, effort: 2)
    #expect(request.url?.path == "/v1/messages")
    #expect(request.value(forHTTPHeaderField: "x-api-key") == "fixture")
    let data = try #require(request.httpBody)
    let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(body["system"] as? String == "instructions")
    let history = try #require(body["messages"] as? [[String: Any]])
    let blocks = try #require(history[1]["content"] as? [[String: Any]])
    #expect(blocks[0]["signature"] as? String == "signed-part")
    #expect(blocks[2]["input"] as? [String: String] == ["q": "term"])
    #expect(history[2]["content"] as? [[String: String]] == results)
    let mixed = try calls.completed(allowed: ["search"]).enumerated().map { index, call in
        ModelWireStream.ToolResult(call: call, output: index == 0 ? "Expected string at $.q" : "ok", isError: index == 0)
    }
    let mixedHistory = try stream.replayMessages(results: mixed)
    let mixedBlocks = try #require(mixedHistory.last?["content"] as? [[String: Any]])
    #expect(mixedBlocks[0]["is_error"] as? Bool == true && mixedBlocks[0]["tool_use_id"] as? String == "id_1")
    #expect(mixedBlocks[1]["is_error"] == nil && mixedBlocks[1]["content"] as? String == "ok")
}

@Test func malformedAndTruncatedToolStreamsCannotFinish() throws {
    var stream = AnthropicMessageStream()
    _ = try stream.consume(["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "t", "name": "search"]])
    #expect(throws: (any Error).self) { try stream.consume(["type": "message_stop"]) }
    #expect(!stream.completed)
    #expect(throws: (any Error).self) { try stream.consume(["type": "error", "error": ["message": "overloaded"]]) }
}

@Test func malformedArgumentsReturnAnthropicToolErrorWithOriginalID() throws {
    var stream = ModelWireStream(format: .anthropic, captureReplay: true)
    var calls = StreamedToolCalls()
    let events: [[String: Any]] = [
        ["type": "content_block_start", "index": 0, "content_block": ["type": "tool_use", "id": "bad", "name": "lookup"]],
        ["type": "content_block_delta", "index": 0, "delta": ["type": "input_json_delta", "partial_json": "{"]],
        ["type": "content_block_stop", "index": 0],
        ["type": "message_delta", "delta": ["stop_reason": "tool_use"]],
        ["type": "message_stop"]
    ]
    for event in events {
        for part in try stream.consume(event)?.delta["tool_calls"] as? [[String: Any]] ?? [] { _ = try calls.append(part) }
    }
    let call = try #require(try calls.checkedBatch(allowed: ["lookup"]).first)
    let error = try #require(call.rejection)
    let replay = try stream.replayMessages(results: [.init(call: call, output: error, isError: true)])
    let blocks = try #require(replay.last?["content"] as? [[String: Any]])
    #expect(blocks.first?["tool_use_id"] as? String == "bad")
    #expect(blocks.first?["is_error"] as? Bool == true)
}
