import Foundation

/// Cross-process handoff task created by Share Extension, Widgets, Control Center, or URL schemes.
public struct PendingShareTask: Codable, Equatable, Identifiable, Sendable {
    public enum Origin: String, Codable, Equatable, Sendable {
        case shareExtension
        case widget
        case controlCenter
        case urlScheme
    }

    public let id: UUID
    public let createdAt: Date
    public let prompt: String
    public let sharedText: String?
    public let sharedURL: URL?
    public let attachmentPaths: [String]
    public let origin: Origin

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        prompt: String,
        sharedText: String? = nil,
        sharedURL: URL? = nil,
        attachmentPaths: [String] = [],
        origin: Origin
    ) {
        self.id = id
        self.createdAt = createdAt
        self.prompt = prompt
        self.sharedText = sharedText
        self.sharedURL = sharedURL
        self.attachmentPaths = attachmentPaths
        self.origin = origin
    }

    /// Composes the user-facing draft text for ChatView.
    public var composedDraft: String {
        var parts: [String] = []
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPrompt.isEmpty { parts.append(trimmedPrompt) }
        if let sharedText = sharedText?.trimmingCharacters(in: .whitespacesAndNewlines), !sharedText.isEmpty {
            parts.append(sharedText)
        }
        if let sharedURL {
            parts.append(sharedURL.absoluteString)
        }
        return parts.joined(separator: "\n\n")
    }
}

/// Atomic file-backed queue for sharing tasks between app extensions and the main app.
public struct PendingShareTaskStore: Sendable {
    public static let defaultAppGroupID = "group.cherryai.com.AI-Hanlin"
    public static let deepLinkScheme = "hanlin"
    public static let deepLinkHost = "share"

    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    public static func shared(appGroupID: String = defaultAppGroupID) -> PendingShareTaskStore {
        if let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return PendingShareTaskStore(directory: container.appending(path: "HanlinQueue", directoryHint: .isDirectory))
        }
        let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL.temporaryDirectory
        return PendingShareTaskStore(directory: fallback.appending(path: "HanlinQueue", directoryHint: .isDirectory))
    }

    private var fileURL: URL { directory.appending(path: "pending-tasks.json") }

    public func list() -> [PendingShareTask] {
        guard let data = try? Data(contentsOf: fileURL),
              let tasks = try? decoder.decode([PendingShareTask].self, from: data) else {
            return []
        }
        return tasks.sorted { $0.createdAt < $1.createdAt }
    }

    public func enqueue(_ task: PendingShareTask) throws {
        var tasks = list().filter { $0.id != task.id }
        tasks.append(task)
        try persist(tasks)
    }

    @discardableResult
    public func consume(_ id: UUID) throws -> PendingShareTask? {
        var tasks = list()
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        let item = tasks.remove(at: index)
        try persist(tasks)
        return item
    }

    public func consumeAll() throws -> [PendingShareTask] {
        let tasks = list()
        if !tasks.isEmpty {
            try persist([])
        }
        return tasks
    }

    public static func deepLinkURL(for taskID: UUID) -> URL {
        URL(string: "\(deepLinkScheme)://\(deepLinkHost)?id=\(taskID.uuidString)")!
    }

    public static func parseShareTaskID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == deepLinkScheme,
              url.host?.lowercased() == deepLinkHost,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let raw = items.first(where: { $0.name == "id" })?.value else {
            return nil
        }
        return UUID(uuidString: raw)
    }

    private func persist(_ tasks: [PendingShareTask]) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try encoder.encode(tasks)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    private var encoder: JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        return enc
    }

    private var decoder: JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
    }
}
