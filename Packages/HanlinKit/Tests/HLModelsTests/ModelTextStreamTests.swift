import Foundation
import Testing
@testable import HLModels

private func replay(_ events: [String], format: ModelWireFormat) async throws -> String {
    let stream = AsyncStream<UInt8> { continuation in
        for event in events {
            for byte in ("data:" + event + "\r\n\r\n").utf8 { continuation.yield(byte) }
        }
        continuation.finish()
    }
    var text = ""
    try await ModelTextStream.read(bytes: stream, format: format) { text += $0 }
    return text
}

@Test func textToolsReplayFourFormatsAndPreserveLiteralSSEPrefix() async throws {
    let fixtures: [(ModelWireFormat, [String])] = [
        (.chat, [#"{"choices":[{"delta":{"content":"data: 甲"}}]}"#,
                 #"{"choices":[{"finish_reason":"stop"}]}"#]),
        (.responses, [#"{"type":"response.output_text.delta","delta":"data: 甲"}"#,
                      #"{"type":"response.completed","response":{"output":[]}}"#]),
        (.gemini, [#"{"candidates":[{"content":{"parts":[{"thought":true,"text":"hidden"},{"text":"data: 甲"}]},"finishReason":"STOP"}]}"#]),
        (.anthropic, [#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
                      #"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"data: 甲"}}"#,
                      #"{"type":"content_block_stop","index":0}"#,
                      #"{"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#, #"{"type":"message_stop"}"#])
    ]
    for (format, events) in fixtures {
        #expect(try await replay(events + ["[DONE]"], format: format) == "data: 甲")
        await #expect(throws: (any Error).self) { try await replay(Array(events.dropLast()) + ["[DONE]"], format: format) }
    }
}

@Test func textToolsRejectPartialOrFailedRewrites() async {
    let partial = #"{"choices":[{"delta":{"content":"draft"}}]}"#
    for tail in [#"{"error":{"message":"quota"}}"#, #"{"choices":[{"finish_reason":"length"}]}"#,
                 #"{"choices":[{"finish_reason":"content_filter"}]}"#, "broken-json", "[DONE]"] {
        await #expect(throws: (any Error).self) { try await replay([partial, tail], format: .chat) }
    }
}

@Test func textRequestsPreservePromptsAndProtocol() throws {
    let endpoint = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    for (format, header, field) in [(ModelWireFormat.chat, "Authorization", "messages"),
        (.responses, "Authorization", "input"), (.gemini, "x-goog-api-key", "contents"), (.anthropic, "x-api-key", "messages")] {
        let request = try ModelTextStream.request(format: format, endpoint: endpoint, key: "fixture", company: "CUSTOM",
            model: "example", messages: [["role": "system", "content": "Translate"], ["role": "user", "content": "Hello"]], temperature: 0.8)
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(request.url?.host == endpoint.host)
        #expect(request.value(forHTTPHeaderField: header) != nil)
        #expect(body[field] != nil)
        #expect(String(decoding: data, as: UTF8.self).contains("Translate"))
    }
}

@Test func refusalCannotReplaceCanvasEvenWithNormalTransportStop() async {
    let chat = [#"{"choices":[{"delta":{"refusal":"declined"}}]}"#, #"{"choices":[{"finish_reason":"stop"}]}"#]
    let responses = [#"{"type":"response.refusal.delta","delta":"declined"}"#,
                     #"{"type":"response.completed","response":{"output":[]}}"#]
    await #expect(throws: (any Error).self) { try await replay(chat, format: .chat) }
    await #expect(throws: (any Error).self) { try await replay(responses, format: .responses) }
    for (reason, expected) in [("model_context_window_exceeded", "length"), ("refusal", "sensitive"), ("stop_sequence", "stop")] {
        var stream = ModelWireStream(format: .anthropic)
        _ = try? stream.consume(["type": "message_delta", "delta": ["stop_reason": reason]])
        let terminal = try? stream.consume(["type": "message_stop"])
        #expect(terminal?.finish == expected)
    }
}

private final class HoldingTextResponse: URLProtocol, @unchecked Sendable {
    static let events = AsyncStream<String>.makeStream()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "cancel.fixture" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(": keepalive\n\n".utf8))
        Self.events.continuation.yield("opened")
    }
    override func stopLoading() {
        Self.events.continuation.yield("stopped")
        Self.events.continuation.finish()
    }
}

@Test(.timeLimit(.minutes(1))) func cancellingConsumerStopsAnOpenModelRequest() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [HoldingTextResponse.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let url = try #require(URL(string: "https://cancel.fixture/v1/chat/completions"))
    let stream = ModelTextStream.stream(request: URLRequest(url: url), format: .chat, session: session)
    let consumer = Task { for try await _ in stream {} }
    var events = HoldingTextResponse.events.stream.makeAsyncIterator()
    #expect(await events.next() == "opened")
    consumer.cancel()
    _ = try? await consumer.value
    #expect(await events.next() == "stopped")
}
