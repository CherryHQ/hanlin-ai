#if DEBUG
import Foundation
import HLFoundation

/// Tee the bytes before SSE parsing. The consumer decides when the protocol round is complete.
struct FixtureByteStream: AsyncSequence {
    typealias Element = UInt8
    let source: URLSession.AsyncBytes
    let capture: SSEFixtureCapture?

    init(source: URLSession.AsyncBytes, provider: String) {
        self.source = source
        let component = provider.filter { $0.isLetter || $0.isNumber || $0 == "-" }
        let directory = URL.cachesDirectory.appending(path: "Tests/Resources/Fixtures")
            .appending(component: component.isEmpty ? "unknown" : component)
        capture = UserDefaults.standard.bool(forKey: "recordSSEFixtures") ? SSEFixtureCapture(directory: directory) : nil
    }

    struct AsyncIterator: AsyncIteratorProtocol {
        var source: URLSession.AsyncBytes.AsyncIterator
        let capture: SSEFixtureCapture?

        mutating func next() async throws -> UInt8? {
            let byte = try await source.next()
            if let byte { capture?.append(byte) }
            return byte
        }
    }

    func makeAsyncIterator() -> AsyncIterator {
        AsyncIterator(source: source.makeAsyncIterator(), capture: capture)
    }

    func finish(completed: Bool) {
        do { try capture?.finish(completed: completed) }
        catch { HanlinLog.models.error("Could not save SSE fixture") }
    }
}
#endif
