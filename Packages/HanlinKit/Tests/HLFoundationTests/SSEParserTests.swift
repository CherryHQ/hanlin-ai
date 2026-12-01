import Testing
import HLFoundation

@Test func parsesSeparateEventsAndMultilineData() {
    var parser = SSEParser()
    let events = [": heartbeat", "event: delta", "data: first", "data:  second", "", "data:", ""]
        .compactMap { parser.consume(line: $0) }
    #expect(events.map(\.name) == ["delta", "message"])
    #expect(events.map(\.data) == ["first\n second", ""])
}

@Test func byteStreamPreservesUTF8DelimitersAndLiteralDataPrefix() async throws {
    let stream = AsyncStream<UInt8> { continuation in
        for byte in "\u{feff}: heartbeat\r\ndata:{\"text\":\"data: 翰林\"}\rdata:second\r\r{\"raw\":true}\n".utf8 {
            continuation.yield(byte)
        }
        continuation.finish()
    }
    var iterator = SSEEvents(stream).makeAsyncIterator()
    #expect(try await iterator.next()?.data == "{\"text\":\"data: 翰林\"}\nsecond")
    #expect(try await iterator.next()?.data == "{\"raw\":true}")
    #expect(try await iterator.next() == nil)
}

@Test func controlOnlyBlocksUpdateCursorAndRetryWithoutEmittingContent() {
    var parser = SSEParser()
    for line in ["id: 轮次-1", "retry: 0250", ""] { #expect(parser.consume(line: line) == nil) }
    #expect(parser.lastEventID == "轮次-1")
    for line in ["id: invalid\u{0}id", "retry: -1", "retry: ２", "retry: 9999999999999999999999999999", "data:\u{301}ok"] {
        #expect(parser.consume(line: line) == nil)
    }
    let event = parser.consume(line: "")
    #expect(event?.data == "\u{301}ok")
    #expect(event?.lastEventID == "轮次-1" && event?.retryMilliseconds == 250)
    for line in ["id", "retry: 0", ""] { #expect(parser.consume(line: line) == nil) }
    #expect(parser.lastEventID.isEmpty && parser.retryMilliseconds == 0)
}

@Test func incompleteSSEIsDiscardedWhileBareJSONStillWorksAtEOF() async throws {
    func bytes(_ input: String) -> AsyncStream<UInt8> {
        AsyncStream { stream in
            for byte in input.utf8 { stream.yield(byte) }
            stream.finish()
        }
    }
    for ending in ["", "\n", "\r\n"] {
        var iterator = SSEEvents(bytes("id: previous\n\nid: partial\ndata: terminal" + ending)).makeAsyncIterator()
        #expect(try await iterator.next() == nil)
        #expect(iterator.lastEventID == "previous")
    }
    var raw = SSEEvents(bytes(#"{"done":true}"#)).makeAsyncIterator()
    #expect(try await raw.next()?.data == #"{"done":true}"#)
}
