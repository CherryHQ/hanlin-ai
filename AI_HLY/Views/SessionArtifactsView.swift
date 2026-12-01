import HLAgent
import HLRuntime
import SwiftUI

struct SessionArtifactsView: View {
    let record: ChatRecords?
    @State private var showingWorkspace = false
    @State private var workspaceEntries: [WorkspaceOutputEntity] = []
    @State private var workspaceError: String?
    @State private var output: WorkspaceOutputEntity?

    private var path: [ChatMessages] {
        guard let record else { return [] }
        let messages = record.messages ?? []
        let tree = SessionTree(messages.map { .init(id: $0.id, parent: $0.parentID, root: $0.isSessionRoot, date: $0.timestamp) })
        let byID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return tree.path(to: tree.selectedLeaf(saved: record.activeLeafID, matching: nil)).compactMap { byID[$0] }
    }

    var body: some View {
        let messages = path
        let canvas = messages.latestCanvasOwner?.canvasVersion ?? record?.canvas
        let blocks = messages.flatMap { $0.codeBlockData ?? [] }
        let cards = messages.flatMap { $0.knowledgeCard ?? [] }
        List {
            if let canvas, !canvas.content.isEmpty {
                Section(canvas.title.isEmpty ? String(localized: "画布") : canvas.title) {
                    if canvas.type == "text" { MarkdownLaTeXView(canvas.content) }
                    else { Text(verbatim: canvas.content).font(.body.monospaced()).textSelection(.enabled) }
                    if let receipt = canvas.lastExecution { openOutput(receipt) }
                }
            }
            if !blocks.isEmpty {
                Section("运行结果") {
                    ForEach(blocks) { block in
                        if let receipt = block.workspace { openOutput(receipt) }
                        else {
                            DisclosureGroup(block.codeType) {
                                if let png = block.plotPNG, let image = UIImage(data: png) {
                                    Image(uiImage: image).resizable().scaledToFit().onDrag { ArtifactDrag.png(png) }
                                }
                                Text(verbatim: block.output).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            ForEach(cards) { card in
                DisclosureGroup(card.title) { MarkdownLaTeXView(card.content) }
            }
            if canvas?.content.isEmpty != false && blocks.isEmpty && cards.isEmpty {
                Text("暂无成果物").foregroundStyle(.secondary)
            }
            Section {
                DisclosureGroup("本机工作区", isExpanded: $showingWorkspace) {
                    if let workspaceError { Text(verbatim: workspaceError) }
                    else if workspaceEntries.isEmpty { Text("暂无运行结果").foregroundStyle(.secondary) }
                    ForEach(workspaceEntries) { entry in
                        Button { output = entry } label: { Label(entry.title, systemImage: "terminal") }
                    }
                }
            }
        }
        .task(id: showingWorkspace) {
            if showingWorkspace { await refreshWorkspace() }
        }
        .refreshable { if showingWorkspace { await refreshWorkspace() } }
        .navigationTitle("成果物")
        .sheet(item: $output) { WorkspaceOutputView(output: $0) }
    }

    private func refreshWorkspace() async {
        do {
            let entries = try await WorkspaceOutputQuery.entries()
            try Task.checkCancellation()
            workspaceEntries = entries
            workspaceError = nil
        } catch {
            if !Task.isCancelled { workspaceError = error.localizedDescription }
        }
    }

    private func openOutput(_ receipt: RunWorkspace.Receipt) -> some View {
        Button {
            output = WorkspaceOutputEntity(id: receipt.id, title: receipt.language.rawValue.uppercased())
        } label: {
            Label(receipt.language.rawValue.uppercased(), systemImage: receipt.hasPlot ? "chart.xyaxis.line" : "terminal")
        }
    }
}
