import Foundation
import SwiftData
import HLAgent
import HLRuntime

@Model final class HLSkillRecord {
    var id = UUID()
    var name = ""
    var summary = ""
    var instructions = ""
    var enabled = true
    var importedMarkdown: String?
    @Attribute(.externalStorage) var attachments: Data?

    init(prompt: PromptRepo) {
        id = prompt.id
        let title = prompt.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = SkillDocument.convertedName(title: title, id: prompt.id)
        summary = title.isEmpty ? String(localized: "自定义提示词") : String(title.prefix(1024))
        instructions = prompt.content ?? ""
    }

    init(package: SkillImport) throws {
        name = package.document.name
        summary = package.document.description
        instructions = package.document.body
        importedMarkdown = package.files["SKILL.md"].flatMap { String(data: $0, encoding: .utf8) }
        let extras = package.files.filter { $0.key != "SKILL.md" }
        if !extras.isEmpty { attachments = try PropertyListEncoder().encode(extras) }
    }

    func bundledFiles() throws -> [String: Data] {
        guard let attachments else { return [:] }
        return try PropertyListDecoder().decode([String: Data].self, from: attachments)
    }

    var path: String { name + "/SKILL.md" }
    var document: SkillDocument { SkillDocument(name: name, description: summary, body: instructions, original: importedMarkdown) }

    static func active(in context: ModelContext) throws -> [HLSkillRecord] {
        var descriptor = FetchDescriptor(predicate: #Predicate<HLSkillRecord> { $0.enabled }, sortBy: [SortDescriptor(\.name)])
        descriptor.propertiesToFetch = [\.id, \.name, \.summary, \.enabled]
        return try context.fetch(descriptor)
    }

    static func read(path: String, advertised: [String: UUID], in context: ModelContext) throws -> String? {
        guard SkillImport.validPath(path), let slash = path.firstIndex(of: "/") else { return nil }
        let main = String(path[..<slash]) + "/SKILL.md"
        guard let id = advertised[main],
              let skill = try context.fetch(FetchDescriptor<HLSkillRecord>(predicate: #Predicate { $0.id == id && $0.enabled })).first,
              skill.path == main else { return nil }
        if path == main { return try skill.document.markdown() }
        let relative = String(path[path.index(after: slash)...])
        guard let data = try skill.bundledFiles()[relative] else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func script(path: String, arguments: [String], advertised: [String: UUID], in context: ModelContext) throws -> SkillScript? {
        guard SkillImport.validPath(path), let split = path.firstIndex(of: "/") else { return nil }
        let main = String(path[..<split]) + "/SKILL.md"
        guard let id = advertised[main],
              let skill = try context.fetch(FetchDescriptor<HLSkillRecord>(predicate: #Predicate { $0.id == id && $0.enabled })).first,
              skill.path == main else { return nil }
        var files = try skill.bundledFiles()
        files["SKILL.md"] = Data(try skill.document.markdown().utf8)
        return SkillScript(path: String(path[path.index(after: split)...]), arguments: arguments, files: files)
    }

    static func convert(_ prompt: PromptRepo, in context: ModelContext) throws -> HLSkillRecord {
        let id = prompt.id
        if let existing = try context.fetch(FetchDescriptor<HLSkillRecord>(predicate: #Predicate { $0.id == id })).first { return existing }
        guard prompt.content?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let skill = HLSkillRecord(prompt: prompt)
        context.insert(skill)
        do { try context.save() } catch { context.delete(skill); throw error }
        return skill
    }
}
