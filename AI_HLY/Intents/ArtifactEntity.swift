import AppIntents
import CoreSpotlight
import OSLog
import HLRuntime
import SwiftData
import SwiftUI

struct ArtifactEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "知识文档"
    static let defaultQuery = ArtifactQuery()
    let id: UUID
    let title: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)") }
}

struct ArtifactQuery: EntityStringQuery {
    @MainActor static func documents(_ predicate: Predicate<KnowledgeRecords>? = nil) throws -> [ArtifactEntity] {
        var request = FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\KnowledgeRecords.lastEdited, order: .reverse)])
        request.propertiesToFetch = [\.id, \.name]
        return try AppDataManager.storage.get().mainContext.fetch(request).map { ArtifactEntity(id: $0.id, title: $0.name) }
    }

    @MainActor func entities(for identifiers: [UUID]) async throws -> [ArtifactEntity] {
        let entities = try Self.documents(#Predicate { identifiers.contains($0.id) })
        let byID = Dictionary(entities.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return identifiers.compactMap { byID[$0] }
    }
    @MainActor func suggestedEntities() async throws -> [ArtifactEntity] { try Self.documents() }
    @MainActor func entities(matching string: String) async throws -> [ArtifactEntity] {
        try Self.documents().filter { $0.title.localizedStandardContains(string) }
    }
}

@available(iOS 27, *)
extension ArtifactQuery: IndexedEntityQuery {
    @MainActor func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        try await ArtifactIndex.shared.rebuild(identifiers)
    }
    @MainActor func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await ArtifactIndex.shared.rebuild(nil)
    }
}

struct OpenArtifactIntent: OpenIntent {
    static let title: LocalizedStringResource = "打开知识文档"
    @Parameter(title: "知识文档") var target: ArtifactEntity

    @MainActor func perform() async throws -> some IntentResult {
        guard try await !ArtifactQuery().entities(for: [target.id]).isEmpty else { throw CocoaError(.fileNoSuchFile) }
        ArtifactNavigation.shared.document = target.id
        return .result()
    }
}

@MainActor final class ArtifactNavigation: ObservableObject {
    static let shared = ArtifactNavigation()
    @Published var document: UUID?
    @Published var output: WorkspaceOutputEntity?
}

@MainActor enum ArtifactIndex {
    static let shared = SpotlightTitleIndex<ArtifactEntity>(
        name: "HanlinSavedDocuments", key: "spotlight.savedDocumentIDs",
        entity: ArtifactEntity.init, snapshot: {
            try ArtifactQuery.documents().map { ($0.id, $0.title) }
        })
}

@MainActor final class SpotlightTitleIndex<Entity: IndexedEntity> where Entity.ID == UUID {
    private let index: CSSearchableIndex
    private let key: String
    private let entity: (UUID, String) -> Entity
    private let snapshot: () async throws -> [(UUID, String)]

    init(name: String, key: String, entity: @escaping (UUID, String) -> Entity, snapshot: @escaping () async throws -> [(UUID, String)]) {
        self.index = CSSearchableIndex(name: name, protectionClass: .complete)
        self.key = key
        self.entity = entity
        self.snapshot = snapshot
    }
    private var indexed: [UUID: String] = [:]
    private var previousWrite: Task<Void, Error>?

    private func serialized(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        let previous = previousWrite
        let task = Task {
            _ = await previous?.result
            try await operation()
        }
        previousWrite = task
        try await task.value
    }

    func submit(_ titles: [UUID: String]) async {
        do {
            try await serialized { try await self.sync(titles) }
        } catch {
            Logger().error("Saved document indexing failed: \(error.localizedDescription, privacy: .private)")
        }
    }

    func refresh() async throws {
        try await serialized { try await self.sync(self.currentTitles()) }
    }

    private func currentTitles() async throws -> [UUID: String] {
        Dictionary(try await snapshot(), uniquingKeysWith: { first, _ in first })
    }

    func rebuild(_ identifiers: [UUID]?) async throws {
        try await serialized {
            let titles = try await self.currentTitles()
            if let identifiers {
                for id in identifiers { self.indexed.removeValue(forKey: id) }
                let missing = Set(identifiers).subtracting(titles.keys)
                if !missing.isEmpty { try await self.index.deleteAppEntities(identifiedBy: Array(missing), ofType: Entity.self) }
            } else {
                self.indexed.removeAll()
            }
            try await self.sync(titles)
        }
    }

    private func sync(_ snapshot: [UUID: String]) async throws {
        let prior = Set((UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)))
        let ids = Set(snapshot.keys)
        let changed = snapshot.compactMap { id, title in
            indexed[id] == title ? nil : entity(id, title)
        }
        let removed = Array(prior.subtracting(ids))
        guard !changed.isEmpty || !removed.isEmpty else { return }
        // Track pending IDs before submitting so deletion also recovers after an interrupted write.
        UserDefaults.standard.set(prior.union(ids).map(\.uuidString), forKey: key)
        do {
            if !removed.isEmpty { try await index.deleteAppEntities(identifiedBy: removed, ofType: Entity.self) }
            if !changed.isEmpty { try await index.indexAppEntities(changed) }
            indexed = snapshot
            UserDefaults.standard.set(ids.map(\.uuidString), forKey: key)
        } catch {
            indexed.removeAll()
            throw error
        }
    }
}

struct ArtifactIndexObserver: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @Query private var documents: [KnowledgeRecords]

    init() {
        var descriptor = FetchDescriptor<KnowledgeRecords>()
        descriptor.propertiesToFetch = [\.id, \.name]
        _documents = Query(descriptor)
    }

    func body(content: Content) -> some View {
        let titles = Dictionary(documents.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        content
            .onChange(of: titles, initial: true) { _, latest in
                Task { await ArtifactIndex.shared.submit(latest) }
            }
            .onReceive(NotificationCenter.default.publisher(for: RunWorkspace.outputsChanged)) { _ in
                refreshOutputs()
            }
            .task { refreshOutputs() }
            .onChange(of: phase) { _, phase in
                if phase == .active { refreshOutputs(); Task { await ArtifactIndex.shared.submit(titles) } }
            }
    }

    private func refreshOutputs() {
        Task {
            do { try await WorkspaceOutputQuery.index.refresh() }
            catch { Logger().error("Workspace indexing failed: \(error.localizedDescription, privacy: .private)") }
        }
    }
}
