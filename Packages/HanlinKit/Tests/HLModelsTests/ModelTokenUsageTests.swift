import Foundation
import Testing
import HLFoundation
import HLModels

@Test func inputCacheAndCumulativeOutputBelongToOneAnthropicRound() throws {
    var stream = ModelWireStream(format: .anthropic)
    _ = try stream.consume(["type": "message_start", "message": ["usage": ["input_tokens": 9, "cache_read_input_tokens": 12, "cache_creation_input_tokens": 4, "output_tokens": 1]]])
    _ = try stream.consume(["type": "message_delta", "usage": ["output_tokens": 6]])
    _ = try stream.consume(["type": "message_delta", "usage": ["output_tokens": 8]])
    #expect(stream.usage.input == 25 && stream.usage.output == 8 && stream.usage.total == 33)
    #expect(stream.usage.cacheRead == 12 && stream.usage.cacheWrite == 4)
}

@Test func nativeUsageSeparatesReasoningFromVisibleOutput() throws {
    var google = ModelWireStream(format: .gemini)
    _ = try google.consume(["usageMetadata": ["promptTokenCount": 13, "candidatesTokenCount": 7, "thoughtsTokenCount": 3, "totalTokenCount": 23]])
    #expect(google.usage.output == 10 && google.usage.reasoning == 3 && google.usage.total == 23)
    var responses = ModelWireStream(format: .responses)
    _ = try responses.consume(["type": "response.completed", "response": ["output": [], "usage": [
        "input_tokens": 12, "output_tokens": 8, "total_tokens": 20, "output_tokens_details": ["reasoning_tokens": 3]]]])
    #expect(responses.usage.output == 8 && responses.usage.reasoning == 3 && responses.usage.total == 20)
    let id = UUID()
    var snapshots = [id: google.usage]
    snapshots[id] = google.usage
    snapshots[UUID()] = responses.usage
    #expect(ModelTokenUsage.reportedTotal(in: try JSONEncoder().encode(snapshots)) == 43)
    #expect(ModelTokenUsage.reportedTotal(in: nil) == nil)
}

@Test func toolRoundConsumesUsageTrailerBeforeSwitchingMessages() async throws {
    let text = "data:" + #"{"choices":[],"usage":{"prompt_tokens":8,"completion_tokens":5,"total_tokens":13}}"# + "\n\ndata:[DONE]\n\n"
    let bytes = AsyncStream<UInt8> { stream in
        for byte in text.utf8 { stream.yield(byte) }
        stream.finish()
    }
    var stream = ModelWireStream(format: .chat)
    _ = try stream.consume(["choices": [["delta": [:], "finish_reason": "tool_calls"]]])
    var events = SSEEvents(bytes).makeAsyncIterator()
    try await stream.readChatTrailer(&events)
    #expect(stream.usage.total == 13)
    #expect(stream.usage.reasoning == nil)
}

@Test func countersArrivingLaterUpdateThePreviousSnapshotWithoutDoubleCounting() throws {
    var anthropic = ModelWireStream(format: .anthropic)
    _ = try anthropic.consume(["type": "message_start", "message": ["usage": ["input_tokens": 4]]])
    _ = try anthropic.consume(["type": "message_delta", "usage": ["cache_read_input_tokens": 3, "output_tokens": 1]])
    #expect(anthropic.usage.total == 8)
    var gemini = ModelWireStream(format: .gemini)
    _ = try gemini.consume(["usageMetadata": ["candidatesTokenCount": 5]])
    for _ in 0..<2 { _ = try gemini.consume(["usageMetadata": ["thoughtsTokenCount": 2]]) }
    #expect(gemini.usage.output == 7)
    var chat = ModelWireStream(format: .chat)
    _ = try chat.consume(["usage": ["prompt_tokens": true, "completion_tokens": -1, "total_tokens": 0]])
    #expect(chat.usage.input == nil && chat.usage.output == nil && chat.usage.total == 0)
}

@Test func repeatedUsageDoesNotEmitAnotherEvent() throws {
    var stream = ModelWireStream(format: .chat)
    let receipt: [String: Any] = ["choices": [], "usage": ["total_tokens": 13]]
    #expect(stream.takeUsageEvent() == nil)
    _ = try stream.consume(receipt)
    guard case let .usage(snapshot) = stream.takeUsageEvent() else {
        Issue.record("Missing usage event")
        return
    }
    #expect(snapshot.total == 13)
    _ = try stream.consume(receipt)
    #expect(stream.takeUsageEvent() == nil)
}
