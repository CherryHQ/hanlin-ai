import Foundation

/// Keep accepted input until the visible conversation has received it.
public struct RunInputQueue {
    public struct Entry: Identifiable, Sendable {
        public let id: UUID
        public let text: String
        let afterResponse: Bool
    }

    private var entries: [Entry] = []
    private var claimed: Set<UUID> = []
    public init() {}
    public var pendingTexts: [String] { entries.map(\.text) }
    public var count: Int { entries.count }

    @discardableResult
    public mutating func append(_ text: String, afterResponse: Bool) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        entries.append(Entry(id: UUID(), text: text, afterResponse: afterResponse))
        return true
    }

    public mutating func claimSteering() -> [Entry] {
        let batch = entries.filter { !$0.afterResponse && !claimed.contains($0.id) }
        claimed.formUnion(batch.map(\.id))
        return batch
    }

    public mutating func acknowledge(_ batch: [Entry]) {
        let ids = Set(batch.map(\.id))
        claimed.subtract(ids)
        entries.removeAll { ids.contains($0.id) }
    }

    public mutating func popNext() -> Entry? {
        guard let first = entries.first else { return nil }
        claimed.remove(first.id)
        entries.removeFirst()
        return first
    }

    public mutating func restore(draft: String) -> String {
        let text = (entries.map(\.text) + [draft]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        self = Self()
        return text
    }
}
