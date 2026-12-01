import Foundation
import Testing
import HLModels

@Test func replaySurvivesRelaunchButStaysBoundToProducerAndVisibleMessage() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    func scope(_ provider: String = "custom", _ model: String = "example", _ format: String = "responses",
               _ endpoint: String = "https://one.example/v1") -> ModelReplayScope {
        ModelReplayScope(provider: provider, model: model, format: format, endpoint: endpoint)
    }
    let id = UUID()
    let items: [[String: Any]] = [
        ["type": "reasoning", "id": "reason-1", "encrypted_content": "opaque+/="],
        ["type": "function_call", "call_id": "call-1", "name": "lookup", "arguments": "{}"],
        ["type": "function_call_output", "call_id": "call-1", "output": "result"]
    ]
    let replay = try #require(ModelTurnReplay(scope: scope(), items: items))
    try ModelReplayStore(directory: folder).save(replay, message: id, text: " 查询\n", toolText: "result")
    let restored = ModelReplayStore(directory: folder)
    let recovered = try #require(restored.load(message: id, text: "查询", toolText: "result", scope: scope()))
    #expect(recovered.first?["encrypted_content"] as? String == "opaque+/=")
    #expect(recovered.last?["call_id"] as? String == "call-1")
    for other in [scope("another"), scope("custom", "different"), scope("custom", "example", "gemini"),
                  scope("custom", "example", "responses", "https://two.example/v1")] {
        #expect(restored.load(message: id, text: "查询", toolText: "result", scope: other) == nil)
    }
    #expect(restored.load(message: id, text: "edited", toolText: "result", scope: scope()) == nil)
    #expect(restored.load(message: id, text: "查询", toolText: "edited", scope: scope()) == nil)
    restored.remove(message: id)
    #expect(restored.load(message: id, text: "查询", toolText: "result", scope: scope()) == nil)
}

@Test func missingOrDamagedReplayFallsBackToOrdinaryHistory() throws {
    let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = ModelReplayStore(directory: folder)
    let scope = ModelReplayScope(provider: "p", model: "m", format: "f", endpoint: "e")
    let id = UUID()
    #expect(store.load(message: id, text: "", toolText: nil, scope: scope) == nil)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data([0, 1, 2]).write(to: folder.appending(component: id.uuidString))
    #expect(store.load(message: id, text: "", toolText: nil, scope: scope) == nil)
}

@Test func compatibleToolFollowupPreservesEveryResultAndOpaqueReasoning() throws {
    var stream = ModelWireStream(format: .chat, captureReplay: true)
    var calls = StreamedToolCalls()
    let details: [[String: Any]] = [["index": 0, "type": "reasoning.encrypted", "data": "opaque+/="]]
    let first: [String: Any] = ["content": "checking", "reasoning_content": "abc", "reasoning_details": details]
    _ = try stream.consume(["choices": [["delta": first]]])
    let tools: [[String: Any]] = [
        ["index": 1, "id": "two", "function": ["name": "weather", "arguments": "{}"]],
        ["index": 0, "id": "one", "function": ["name": "calendar", "arguments": "{}"]]
    ]
    let event = try #require(try stream.consume(["choices": [["delta": ["tool_calls": tools, "reasoning_content": "def"],
                                                             "finish_reason": "tool_calls"]]]))
    for tool in try #require(event.delta["tool_calls"] as? [[String: Any]]) { _ = try calls.append(tool) }
    let results = try calls.completed(allowed: ["weather", "calendar"]).map { ModelWireStream.ToolResult(call: $0, output: "reply-" + $0.id) }
    let items = try stream.replayMessages(results: results)
    #expect(items.count == 3)
    #expect(items[0]["content"] as? String == "checking")
    #expect(items[0]["reasoning_content"] as? String == "abcdef")
    #expect((items[0]["reasoning_details"] as? [[String: Any]])?.first?["data"] as? String == "opaque+/=")
    #expect((items[0]["tool_calls"] as? [[String: Any]])?.compactMap { $0["id"] as? String } == ["one", "two"])
    #expect(items.dropFirst().compactMap { $0["tool_call_id"] as? String } == ["one", "two"])
    #expect(items.dropFirst().compactMap { $0["content"] as? String } == ["reply-one", "reply-two"])
    #expect(throws: (any Error).self) { try stream.replayMessages() }
}

@Test func storedReplayDoesNotCrossCredentialsOrTruncatedTurns() throws {
    func scope(_ key: String?) -> ModelReplayScope {
        ModelReplayScope(provider: "P", model: "M", format: "Chat", endpoint: "https://example.org", credential: key)
    }
    let replay = try #require(ModelTurnReplay(scope: scope("account-A"), items: [["content": "opaque"]]))
    let encoded = try JSONEncoder().encode(replay)
    #expect(!String(decoding: encoded, as: UTF8.self).contains("account-A"))
    let restored = try JSONDecoder().decode(ModelTurnReplay.self, from: encoded)
    #expect(restored.messages(for: scope("account-A")) != nil)
    #expect(restored.messages(for: scope("account-B")) == nil)
    #expect(restored.messages(for: scope(nil)) == nil)
    var stream = ModelWireStream(format: .chat, captureReplay: true)
    _ = try stream.consume(["choices": [["delta": ["reasoning_content": "partial"]]]])
    #expect(throws: (any Error).self) { try stream.replayMessages() }
}
