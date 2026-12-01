import Foundation
import UniformTypeIdentifiers

enum ArtifactDrag {
    static func png(_ data: Data) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = "plot.png"
        provider.registerDataRepresentation(forTypeIdentifier: UTType.png.identifier, visibility: .all) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    static func document(title: String, markdown: String) -> NSItemProvider {
        let provider = NSItemProvider()
        let allowed = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).inverted
        let name = String(title.unicodeScalars.filter(allowed.contains).prefix(48)).trimmingCharacters(in: .whitespacesAndNewlines)
        provider.suggestedName = (name.isEmpty ? String(localized: "知识文档") : name) + ".md"
        let type = UTType(filenameExtension: "md") ?? .plainText
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .all) { completion in
            completion(Data(markdown.utf8), nil)
            return nil
        }
        provider.registerObject(markdown as NSString, visibility: .all)
        return provider
    }
}
