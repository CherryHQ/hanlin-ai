import HLAgent
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

private struct ExportedSkill: FileDocument {
    static let readableContentTypes: [UTType] = [.folder]
    let document: SkillDocument
    let extras: [String: Data]
    init(_ document: SkillDocument, extras: [String: Data]) { self.document = document; self.extras = extras }
    init(configuration: ReadConfiguration) throws { throw CocoaError(.fileReadUnsupportedScheme) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let root = FileWrapper(directoryWithFileWrappers: [:])
        var files = extras
        files["SKILL.md"] = Data(try document.markdown().utf8)
        for (path, bytes) in files {
            guard SkillImport.validPath(path) else { throw CocoaError(.fileWriteInvalidFileName) }
            let parts = path.components(separatedBy: "/")
            var parent = root
            for part in parts.dropLast() {
                if let child = parent.fileWrappers?[part] { parent = child }
                else {
                    let child = FileWrapper(directoryWithFileWrappers: [:])
                    child.preferredFilename = part
                    parent.addFileWrapper(child)
                    parent = child
                }
            }
            parent.addRegularFile(withContents: bytes, preferredFilename: parts.last!)
        }
        return root
    }
}

struct SkillLibraryView: View {
    @Query(sort: \HLSkillRecord.name) private var skills: [HLSkillRecord]
    @Environment(\.modelContext) private var context

    @State private var enteringURL = false
    @State private var urlInput = ""
    @State private var picking = false
    @State private var loading = false
    @State private var preview: SkillImport?
    @State private var failure: String?

    var body: some View {
        List {
            Button("从文件导入技能", systemImage: "square.and.arrow.down") { picking = true }.disabled(loading)
            Button("从链接导入技能", systemImage: "link") { enteringURL = true }.disabled(loading)
            if loading { ProgressView() }
            if skills.isEmpty { Text("在提示词上向右轻扫，可转换为技能。") }
            ForEach(skills) { skill in
                NavigationLink { SkillEditor(skill: skill) } label: {
                    VStack(alignment: .leading) {
                        Text(verbatim: skill.summary)
                        Text(verbatim: skill.path).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }.onDelete { offsets in
                for index in offsets { context.delete(skills[index]) }
            }
        }
        .navigationTitle("技能库")
        .fileImporter(isPresented: $picking, allowedContentTypes: [.zip, .folder, .plainText, UTType(filenameExtension: "md") ?? .text]) { selection in
            guard case .success(let url) = selection else { return }
            loading = true
            Task {
                defer { loading = false }
                do {
                    preview = try await Task.detached(priority: .userInitiated) {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        var error: NSError?
                        var package: Result<SkillImport, Error>?
                        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { readable in
                            package = Result { try SkillPackageLoader.read(readable) }
                        }
                        if let error { throw error }
                        guard let package else { throw CocoaError(.fileReadUnknown) }
                        return try package.get()
                    }.value
                } catch { failure = error.localizedDescription }
            }
        }
        .alert("从链接导入技能", isPresented: $enteringURL) {
            TextField("HTTPS / GitHub URL", text: $urlInput).textInputAutocapitalization(.never).keyboardType(.URL).autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("预览") {
                let input = urlInput
                loading = true
                Task {
                    defer { loading = false }
                    do { preview = try await SkillPackageLoader.download(SkillSource(input)); urlInput = "" }
                    catch { failure = error.localizedDescription }
                }
            }.disabled(urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .sheet(item: $preview) { package in
            SkillInstallView(package: package)
        }
        .alert("错误", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(verbatim: failure ?? "") }
    }
}

struct SkillEditor: View {
    @Bindable var skill: HLSkillRecord
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var summary: String
    @State private var bodyText: String
    @State private var enabled: Bool
    @State private var exporting = false
    @State private var scriptPaths: [String] = []
    @State private var exportDocument: ExportedSkill?
    @State private var error = ""

    init(skill: HLSkillRecord) {
        self.skill = skill
        _summary = State(initialValue: skill.summary)
        _bodyText = State(initialValue: skill.instructions)
        _enabled = State(initialValue: skill.enabled)
    }

    private var valid: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && summary.count <= 1024 &&
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            Toggle("允许聊天使用", isOn: $enabled)
            Section("技能说明") { TextField("技能说明", text: $summary, axis: .vertical) }
            Section("SKILL.md") {
                TextEditor(text: $bodyText).frame(minHeight: 180)
                Text(verbatim: skill.path).font(.caption).foregroundStyle(.secondary)
            }
            if !scriptPaths.isEmpty {
                Section("脚本文件") {
                    ForEach(scriptPaths, id: \.self) { path in
                        NavigationLink(path) { SkillScriptEditor(skill: skill, path: path) }
                    }
                }
            }
            Button("导出技能目录") {
                do {
                    exportDocument = ExportedSkill(SkillDocument(name: skill.name, description: summary, body: bodyText, original: skill.importedMarkdown),
                                                   extras: try skill.bundledFiles())
                    exporting = true
                } catch { self.error = error.localizedDescription }
            }.disabled(!valid)
            if !error.isEmpty { Text(verbatim: error) }
        }
        .task(id: skill.id) {
            do { scriptPaths = try skill.bundledFiles().keys.filter { $0.hasPrefix("scripts/") && ["py", "js"].contains(($0 as NSString).pathExtension.lowercased()) }.sorted() }
            catch { self.error = error.localizedDescription }
        }
        .navigationTitle("技能")
        .toolbar {
            Button("保存") {
                let previous = (skill.summary, skill.instructions, skill.enabled)
                (skill.summary, skill.instructions, skill.enabled) = (summary, bodyText, enabled)
                do { try context.save(); dismiss() }
                catch { (skill.summary, skill.instructions, skill.enabled) = previous; self.error = error.localizedDescription }
            }.disabled(!valid)
        }
        .fileExporter(isPresented: $exporting, document: exportDocument,
                      contentType: .folder, defaultFilename: skill.name) { result in
            if case .failure(let failure) = result { error = failure.localizedDescription }
        }
    }
}

private struct SkillInstallView: View {
    let package: SkillImport
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var failure = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(verbatim: package.document.name).font(.headline)
                    Text(verbatim: package.document.description)
                }
                findings("脚本文件", package.scripts)
                findings("可能的脚本调用", package.indicators)
                findings("外部地址", package.addresses)
                findings("较大文件", package.largeFiles)
                if package.scripts.isEmpty && package.indicators.isEmpty && package.addresses.isEmpty && package.largeFiles.isEmpty {
                    Text("扫描未发现脚本调用、外部地址或较大文件。")
                }
                DisclosureGroup("包内文件") {
                    ForEach(package.files.keys.sorted(), id: \.self) { path in Text(verbatim: path) }
                }
                DisclosureGroup("技能正文") { Text(verbatim: package.document.body).textSelection(.enabled) }
                if !failure.isEmpty { Text(verbatim: failure) }
            }
            .navigationTitle("安装预览")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("安装") { install() } }
            }
        }
    }

    @ViewBuilder private func findings(_ title: LocalizedStringKey, _ values: [String]) -> some View {
        if !values.isEmpty {
            Section(title) { ForEach(values, id: \.self) { Text(verbatim: $0).textSelection(.enabled) } }
        }
    }

    private func install() {
        do {
            let name = package.document.name
            let lookup = FetchDescriptor<HLSkillRecord>(predicate: #Predicate { $0.name == name })
            guard try context.fetchCount(lookup) == 0 else {
                failure = String(localized: "已有同名技能。")
                return
            }
            let entry = try HLSkillRecord(package: package)
            context.insert(entry)
            do { try context.save() } catch { context.delete(entry); throw error }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}

private struct SkillScriptEditor: View {
    let skill: HLSkillRecord
    let path: String
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var source = ""
    @State private var original: Data?
    @State private var failure = ""

    var body: some View {
        VStack {
            TextEditor(text: $source).font(.body.monospaced()).autocorrectionDisabled().textInputAutocapitalization(.never)
            if !failure.isEmpty { Text(verbatim: failure) }
        }
        .padding()
        .navigationTitle((path as NSString).lastPathComponent)
        .task {
            do {
                guard let bytes = try skill.bundledFiles()[path], let text = String(data: bytes, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
                original = bytes
                source = text
            } catch { failure = error.localizedDescription }
        }
        .toolbar {
            Button("保存") {
                do {
                    var files = try skill.bundledFiles()
                    guard files[path] == original else { throw CocoaError(.fileWriteFileExists) }
                    files[path] = Data(source.utf8)
                    var package = files
                    package["SKILL.md"] = Data(try skill.document.markdown().utf8)
                    _ = try SkillImport(files: package)
                    let previous = skill.attachments
                    skill.attachments = try PropertyListEncoder().encode(files)
                    do { try context.save() }
                    catch { skill.attachments = previous; throw error }
                    dismiss()
                } catch { failure = error.localizedDescription }
            }.disabled(original == nil)
        }
    }
}
