/// Removes one echoed speaker label at the start of a reply, across arbitrary stream boundaries.
public struct HistoryPrefixFilter {
    private let labels: Set<String>
    private var pending = ""
    private var resolved = false

    public init(speakers: [String]) {
        labels = Set(Set(speakers).flatMap { ["<历史记录中\($0)的发言/>", "<Message from \($0) in the historical record/>"] })
    }

    public mutating func append(_ delta: String) -> String {
        guard !resolved, !delta.isEmpty else { return delta }
        pending += delta
        if let label = labels.first(where: { pending.hasPrefix($0) }) {
            let remainder = String(pending.dropFirst(label.count))
            pending = ""
            resolved = true
            return remainder
        }
        if labels.contains(where: { $0.hasPrefix(pending) }) { return "" }
        return finish()
    }

    public mutating func finish() -> String {
        resolved = true
        defer { pending = "" }
        return pending
    }
}
