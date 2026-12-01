import SwiftUI
import UniformTypeIdentifiers

enum ChatDropItem {
    case text(String), image(UIImage), document(URL)

    static let acceptedTypes = ChatDocumentTypes.supported + [.image, .text, .url]
    private static let extensions = Set(["csv", "py", "txt", "md", "json", "log", "html", "pdf", "docx", "xlsx", "pptx"])

    /// Start every provider while the drop session is valid. Preserve the source's ordering.
    @MainActor static func receive(_ providers: [NSItemProvider], completion: @escaping ([Result<Self, Error>]) -> Void) -> Bool {
        guard !providers.isEmpty else { return false }
        var results = Array<Result<Self, Error>?>(repeating: nil, count: providers.count)
        var remaining = providers.count
        for (index, provider) in providers.enumerated() {
            load(provider) { result in
                DispatchQueue.main.async {
                    results[index] = result
                    remaining -= 1
                    if remaining == 0 { completion(results.compactMap { $0 }) }
                }
            }
        }
        return true
    }

    private static func load(_ provider: NSItemProvider, completion: @escaping (Result<Self, Error>) -> Void) {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let suggested = provider.suggestedName.map { ($0 as NSString).lastPathComponent }
        if let image = types.first(where: { $0.conforms(to: .image) }) {
            provider.loadDataRepresentation(forTypeIdentifier: image.identifier) { data, error in
                guard let data, let decoded = UIImage(data: data) else {
                    completion(.failure(error ?? CocoaError(.fileReadCorruptFile))); return
                }
                completion(.success(.image(decoded)))
            }
        } else if let type = types.first(where: { candidate in
            guard ChatDocumentTypes.supported.contains(where: { candidate.conforms(to: $0) }) else { return false }
            if candidate == .html && provider.canLoadObject(ofClass: NSString.self) && suggested == nil && !types.contains(.fileURL) { return false }
            return !candidate.conforms(to: .plainText) || types.contains(.fileURL) ||
                suggested.map { extensions.contains(($0 as NSString).pathExtension.lowercased()) } == true ||
                candidate.conforms(to: .sourceCode) || candidate == .commaSeparatedText || candidate == .log
        }) {
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else { completion(.failure(error ?? CocoaError(.fileNoSuchFile))); return }
                completion(Result { try copyDocument(url, suggested: suggested, type: type) })
            }
        } else if types.contains(.fileURL) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                guard let url, url.isFileURL, url.startAccessingSecurityScopedResource() else {
                    completion(.failure(error ?? CocoaError(.fileReadNoPermission))); return
                }
                defer { url.stopAccessingSecurityScopedResource() }
                completion(Result {
                    let type = UTType(filenameExtension: url.pathExtension)
                    if type?.conforms(to: .image) == true, let image = UIImage(contentsOfFile: url.path) { return .image(image) }
                    return try copyDocument(url, suggested: url.lastPathComponent, type: type)
                })
            }
        } else if provider.canLoadObject(ofClass: NSString.self) {
            provider.loadObject(ofClass: NSString.self) { text, error in
                if let text = text as? String { completion(.success(.text(text))) }
                else { completion(.failure(error ?? CocoaError(.fileReadCorruptFile))) }
            }
        } else if provider.canLoadObject(ofClass: NSURL.self) {
            provider.loadObject(ofClass: NSURL.self) { item, error in
                if let url = item as? URL, !url.isFileURL { completion(.success(.text(url.absoluteString))) }
                else { completion(.failure(error ?? CocoaError(.fileReadUnsupportedScheme))) }
            }
        } else { completion(.failure(CocoaError(.fileReadUnsupportedScheme))) }
    }

    private static func copyDocument(_ source: URL, suggested: String?, type: UTType?) throws -> Self {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
        var name = [suggested, source.lastPathComponent].compactMap { $0 }.first { !["", ".", "..", "/"].contains($0) } ?? "attachment"
        if !extensions.contains((name as NSString).pathExtension.lowercased()), let ext = type?.preferredFilenameExtension {
            name += "." + ext
        }
        guard extensions.contains((name as NSString).pathExtension.lowercased()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let folder = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let copy = folder.appending(component: name)
        do { try FileManager.default.copyItem(at: source, to: copy) }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
        return .document(copy)
    }
}

struct ChatAttachmentDrop: ViewModifier {
    @Binding var text: String
    @Binding var images: [UIImage]
    @Binding var documents: [URL]
    let acceptsImages: Bool
    @State private var failure: String?

    func body(content: Content) -> some View {
        content.onDrop(of: ChatDropItem.acceptedTypes, isTargeted: nil) { providers in
            ChatDropItem.receive(providers) { results in
                var firstError: String?
                for result in results {
                    switch result {
                    case .success(.text(let value)):
                        if !value.isEmpty { text += (text.isEmpty ? "" : "\n") + value }
                    case .success(.image(let image)):
                        if acceptsImages && images.count < 5 { images.append(image) }
                        else { firstError = firstError ?? String(localized: "当前模型无法再添加图片。") }
                    case .success(.document(let url)):
                        if documents.count < 5 { documents.append(url) }
                        else {
                            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                            firstError = firstError ?? String(localized: "每次最多添加五份文档。")
                        }
                    case .failure(let error): firstError = firstError ?? error.localizedDescription
                    }
                }
                failure = firstError
            }
        }
        .alert("无法添加附件", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("确定", role: .cancel) {}
        } message: { Text(verbatim: failure ?? "") }
    }
}
