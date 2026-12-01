import Foundation

public struct SkillDocument: Sendable {
    public let name: String
    public let description: String
    public let body: String
    public let original: String?
    public var path: String { name + "/SKILL.md" }

    public init(name: String, description: String, body: String, original: String? = nil) {
        self.original = original
        self.name = name
        self.description = description
        self.body = body
    }

    public static func convertedName(title: String, id: UUID) -> String {
        let latin = title.applyingTransform(.toLatin, reverse: false) ?? title
        let folded = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        let parts = folded.utf8.split { !(97...122).contains($0) && !(48...57).contains($0) }
        let slug = parts.map { String(decoding: $0, as: UTF8.self) }.joined(separator: "-")
        let prefix = String(slug.prefix(27)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return (prefix.isEmpty ? "skill" : prefix) + "-" + id.uuidString.lowercased()
    }

    public func markdown() throws -> String {
        // JSON string literals are also valid double-quoted YAML scalars.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        let summary = String(decoding: try encoder.encode(description), as: UTF8.self)
        if let original {
            let header = try SkillHeader(original)
            if header.name == name {
                if header.description == description && header.body == body { return original }
                var lines = header.lines
                if header.description != description { lines.replaceSubrange(header.descriptionRange, with: ["description: " + summary]) }
                return lines.joined(separator: "\n") + "\n\n" + body
            }
        }
        return "---\nname: " + name + "\ndescription: " + summary + "\n---\n\n" + body
    }
}
