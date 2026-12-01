import AppIntents
import CoreSpotlight
import HLRuntime
import SwiftUI

struct WorkspaceOutputEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "运行结果"
    static let defaultQuery = WorkspaceOutputQuery()
    let id: UUID
    let title: String
    var displayRepresentation: DisplayRepresentation { .init(title: "\(title)") }
}

struct WorkspaceOutputQuery: EntityStringQuery {
    @MainActor static let index = SpotlightTitleIndex<WorkspaceOutputEntity>(
        name: "HanlinWorkspaceOutputs", key: "spotlight.workspaceOutputIDs",
        entity: WorkspaceOutputEntity.init,
        snapshot: { try await entries().map { ($0.id, $0.title) } })

    static func entries() async throws -> [WorkspaceOutputEntity] {
        try await RunWorkspace.local.outputs().map { entry in
            let kind: String
            switch entry.language {
            case .python: kind = "Python"
            case .javascript: kind = "JavaScript"
            case .sql: kind = "SQL"
            case nil: kind = String(localized: "工具输出")
            }
            return WorkspaceOutputEntity(id: entry.id, title: entry.title ?? "\(kind) · \(entry.modified.formatted(date: .abbreviated, time: .standard))")
        }
    }

    func entities(for identifiers: [UUID]) async throws -> [WorkspaceOutputEntity] {
        let byID = Dictionary(uniqueKeysWithValues: try await Self.entries().map { ($0.id, $0) })
        return identifiers.compactMap { byID[$0] }
    }
    func suggestedEntities() async throws -> [WorkspaceOutputEntity] { try await Self.entries() }
    func entities(matching string: String) async throws -> [WorkspaceOutputEntity] {
        try await Self.entries().filter { $0.title.localizedStandardContains(string) }
    }
}

@available(iOS 27, *)
extension WorkspaceOutputQuery: IndexedEntityQuery {
    func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        try await Self.index.rebuild(identifiers)
    }
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        try await Self.index.rebuild(nil)
    }
}

struct OpenWorkspaceOutputIntent: OpenIntent {
    static let title: LocalizedStringResource = "打开运行结果"
    @Parameter(title: "运行结果") var target: WorkspaceOutputEntity
    @MainActor func perform() async throws -> some IntentResult {
        guard let output = try await WorkspaceOutputQuery().entities(for: [target.id]).first else { throw CocoaError(.fileNoSuchFile) }
        ArtifactNavigation.shared.output = output
        return .result()
    }
}

struct WorkspaceOutputView: View {
    let output: WorkspaceOutputEntity
    @State private var exportingWorkbook = false
    @State private var result: RunWorkspace.Result?
    @State private var failure: String?
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading) {
                    if let result {
                        if let png = result.png, let image = UIImage(data: png) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .onDrag { ArtifactDrag.png(png) }
                        }
                        Text(verbatim: result.text).font(.body.monospaced()).textSelection(.enabled)
                            .draggable(result.text)
                    } else if failure == nil { ProgressView() }
                    if let failure { Text(verbatim: failure) }
                }.frame(maxWidth: .infinity, alignment: .leading).padding()
            }
            .navigationTitle(output.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if result?.workbook != nil { Button("导出 Excel 工作簿") { exportingWorkbook = true } }
                Button("完成") { dismiss() }
            }
        }
        .fileExporter(isPresented: $exportingWorkbook, document: result?.workbook.map { WorkbookFile(data: $0) },
                      contentType: WorkbookFile.type, defaultFilename: "Query Results.xlsx") { outcome in
            if case .failure(let error) = outcome { failure = error.localizedDescription }
        }
        .hanlinHandoff(.output, id: result == nil ? nil : output.id, title: String(localized: "打开运行结果"))
        .task(id: output.id) {
            result = nil
            failure = nil
            do { result = try await RunWorkspace.local.openOutput(output.id) }
            catch { failure = error.localizedDescription }
        }
    }
}
