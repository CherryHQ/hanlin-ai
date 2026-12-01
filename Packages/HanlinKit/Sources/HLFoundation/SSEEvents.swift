import Foundation

/// Pulls one event at a time and leaves network cancellation with the caller.
public struct SSEEvents<Bytes: AsyncSequence>: AsyncSequence where Bytes.Element == UInt8 {
    public typealias Element = SSEParser.Event
    private let bytes: Bytes

    public init(_ bytes: Bytes) { self.bytes = bytes }

    public func makeAsyncIterator() -> Iterator {
        Iterator(bytes: bytes.makeAsyncIterator())
    }

    public struct Iterator: AsyncIteratorProtocol {
        fileprivate var bytes: Bytes.AsyncIterator
        private var parser = SSEParser()
        private var skipLF = false
        private var firstLine = true
        private var ended = false

        public var lastEventID: String { parser.lastEventID }
        public var retryMilliseconds: Int? { parser.retryMilliseconds }

        fileprivate init(bytes: Bytes.AsyncIterator) { self.bytes = bytes }

        public mutating func next() async throws -> Element? {
            guard !ended else { return nil }
            var buffer: [UInt8] = []
            while let byte = try await bytes.next() {
                if skipLF {
                    skipLF = false
                    if byte == 10 { continue }
                }
                if byte == 10 || byte == 13 {
                    skipLF = byte == 13
                    if let event = consume(buffer) { return event }
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    buffer.append(byte)
                }
            }
            ended = true
            if !buffer.isEmpty, let event = consume(buffer) { return event }
            // SSE records require a blank line. EOF inside a record cannot authorize a tool call.
            return nil
        }

        private mutating func consume(_ buffer: [UInt8]) -> Element? {
            var line = String(decoding: buffer, as: UTF8.self)
            if firstLine {
                firstLine = false
                if line.first == "\u{feff}" { line.removeFirst() }
            }
            // Some compatible endpoints send newline-delimited JSON directly.
            if !parser.hasPendingFields && (line.first == "{" || line == "[DONE]") {
                return Element(name: "message", data: line, lastEventID: parser.lastEventID, retryMilliseconds: parser.retryMilliseconds)
            }
            return parser.consume(line: line)
        }
    }
}
