import Foundation
import HLAgent
import Testing

@Test func convertedSkillHasStablePackageNameAndPreservesOriginalMarkdown() throws {
    let id = UUID()
    for title in ["中文：会议纪要", "../../Case TEST", String(repeating: "a", count: 200), "🗝"] {
        let name = SkillDocument.convertedName(title: title, id: id)
        #expect(name.count <= 64 && name.wholeMatch(of: /[a-z0-9]+(-[a-z0-9]+)*/) != nil)
        #expect(name == SkillDocument.convertedName(title: title, id: id))
        let document = SkillDocument(name: name, description: "Use: \"会议\"\n---", body: "## Notes\n\n保留正文\n")
        let text = try document.markdown()
        #expect(document.path == name + "/SKILL.md")
        #expect(text.hasSuffix("\n---\n\n## Notes\n\n保留正文\n"))
        #expect(text.contains(#"description: "Use: \"会议\"\n---""#))
    }
}
