import Foundation

public struct SessionTree {
    public struct Node {
        public let id: UUID
        let parent: UUID?
        let root: Bool
        let date: Date

        public init(id: UUID, parent: UUID?, root: Bool, date: Date) {
            self.id = id
            self.parent = parent
            self.root = root
            self.date = date
        }
    }

    public let leaves: [UUID]
    private let parents: [UUID: UUID]
    private let ids: Set<UUID>

    public init(_ nodes: [Node]) {
        let ordered = nodes.sorted { a, b in
            a.date == b.date ? a.id.uuidString < b.id.uuidString : a.date < b.date
        }
        var parents: [UUID: UUID] = [:]
        var lastLegacy: UUID?
        for node in ordered {
            if let parent = node.parent {
                parents[node.id] = parent
            } else if !node.root {
                parents[node.id] = lastLegacy
                lastLegacy = node.id
            }
        }
        self.parents = parents
        ids = Set(nodes.map(\.id))
        let ancestors = Set(parents.values)
        leaves = ordered.map(\.id).filter { !ancestors.contains($0) }
    }

    public func parent(of id: UUID) -> UUID? { parents[id] }

    public func path(to leaf: UUID?) -> [UUID] {
        var result: [UUID] = []
        var seen = Set<UUID>()
        var next = leaf
        while let id = next, ids.contains(id), seen.insert(id).inserted {
            result.append(id)
            next = parents[id]
        }
        return result.reversed()
    }

    public func selectedLeaf(saved: UUID?, matching message: UUID?) -> UUID? {
        let preferred = saved.flatMap { leaves.contains($0) ? $0 : nil } ?? leaves.last
        guard let message, !path(to: preferred).contains(message) else { return preferred }
        return leaves.reversed().first { path(to: $0).contains(message) } ?? preferred
    }
}
