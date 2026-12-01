import CryptoKit
import Foundation

/// Binds opaque provider output to the exact routing context that produced it.
public struct ModelReplayScope: Codable, Equatable, Sendable {
    let provider: String
    let model: String
    let format: String
    let endpointDigest: Data
    private let credentialDigest: Data?

    public init(provider: String, model: String, format: String, endpoint: String, credential: String? = nil) {
        self.provider = provider
        self.model = model
        self.format = format
        credentialDigest = credential.map { Data(SHA256.hash(data: Data($0.utf8))) }
        self.endpointDigest = Data(SHA256.hash(data: Data(endpoint.utf8)))
    }
}

public struct ModelTurnReplay: Codable, Sendable {
    private let scope: ModelReplayScope
    private let items: Data

    public init?(scope: ModelReplayScope, items: [[String: Any]]) {
        guard !items.isEmpty, JSONSerialization.isValidJSONObject(items),
              let data = try? JSONSerialization.data(withJSONObject: items) else { return nil }
        self.scope = scope
        self.items = data
    }

    public func messages(for target: ModelReplayScope) -> [[String: Any]]? {
        guard scope == target else { return nil }
        return try? JSONSerialization.jsonObject(with: items) as? [[String: Any]]
    }
}

/// Replay is optional: missing local files (including on a second device) use normal history.
public struct ModelReplayStore: Sendable {
    private struct Entry: Codable {
        let version: Int
        let fingerprint: Data
        let replay: ModelTurnReplay
    }

    private let directory: URL
    public init(directory: URL) { self.directory = directory }

    private func fingerprint(_ text: String, toolText: String?) -> Data {
        let fields = [text.trimmingCharacters(in: .whitespacesAndNewlines), toolText ?? ""]
        var digest = SHA256()
        for field in fields {
            let data = Data(field.utf8)
            var size = UInt64(data.count).bigEndian
            withUnsafeBytes(of: &size) { digest.update(bufferPointer: $0) }
            digest.update(data: data)
        }
        return Data(digest.finalize())
    }

    public func save(_ replay: ModelTurnReplay, message: UUID, text: String, toolText: String?) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var folder = directory
        var flags = URLResourceValues()
        flags.isExcludedFromBackup = true
        try folder.setResourceValues(flags)
        let entry = Entry(version: 1, fingerprint: fingerprint(text, toolText: toolText), replay: replay)
        let data = try PropertyListEncoder().encode(entry)
        try data.write(to: directory.appending(component: message.uuidString), options: [.atomic, .completeFileProtection])
    }

    public func load(message: UUID, text: String, toolText: String?, scope: ModelReplayScope) -> [[String: Any]]? {
        let url = directory.appending(component: message.uuidString)
        guard let data = try? Data(contentsOf: url),
              let entry = try? PropertyListDecoder().decode(Entry.self, from: data), entry.version == 1,
              entry.fingerprint == fingerprint(text, toolText: toolText) else { return nil }
        return entry.replay.messages(for: scope)
    }

    public func remove(message: UUID) {
        try? FileManager.default.removeItem(at: directory.appending(component: message.uuidString))
    }
}
