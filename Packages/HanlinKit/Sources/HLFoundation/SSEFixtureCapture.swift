import Foundation

/// Opt-in recording of consumed wire bytes. A single stream task owns each capture.
public final class SSEFixtureCapture {
    private let directory: URL
    private let limit: Int
    private var data: Data? = Data()

    public init(directory: URL, limit: Int = 8 * 1024 * 1024) {
        self.directory = directory
        self.limit = limit
    }

    public func append(_ byte: UInt8) {
        guard let count = data?.count else { return }
        guard count < limit else { data = nil; return }
        data?.append(byte)
    }

    @discardableResult
    public func finish(completed: Bool) throws -> URL? {
        guard let bytes = data else { return nil }
        data = nil
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let filename = UUID().uuidString + (completed ? ".sse" : ".incomplete.sse")
        let url = directory.appending(component: filename)
        try bytes.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }
}
