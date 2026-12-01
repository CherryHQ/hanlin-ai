import Foundation
import Testing
import HLAgent

@Test func packageReviewPreservesBodyAndReportsAssetsBeforeInstallation() throws {
    let source = "---\nname: meeting\ndescription: >-\n  Prepare\n  meeting notes\nlicense: MIT\n---\n\nRead references/notes.md\n"
    let files = ["SKILL.md": Data(source.utf8), "scripts/report.py": Data("fetch('https://example.org/notes')".utf8),
                 "references/notes.md": Data("Sample".utf8)]
    let package = try SkillImport(files: files, folderName: "meeting")
    #expect(package.document.description == "Prepare meeting notes")
    #expect(package.scripts == ["scripts/report.py"] && package.indicators == ["scripts/report.py"])
    #expect(package.addresses == ["https://example.org/notes"])
    let preserved = SkillDocument(name: "meeting", description: package.document.description, body: package.document.body, original: source)
    #expect(try preserved.markdown() == source)
    let edited = SkillDocument(name: "meeting", description: "Revised", body: "New body", original: source)
    #expect(try edited.markdown().contains("license: MIT\n---\n\nNew body"))
    #expect(throws: (any Error).self) { try SkillImport(files: files, folderName: "other") }
}

@Test func importChecksPackageBoundariesAndSupportsStandaloneMarkdown() throws {
    let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    let folder = root.appending(component: "test")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = folder.appending(component: "SKILL.md")
    let source = SkillDocument(name: "test", description: "中文：hello", body: "text\n")
    try Data(try source.markdown().utf8).write(to: file)
    #expect(try SkillImport.read(file).document.description == source.description)
    #expect(try SkillImport.read(folder).document.body == source.body)
    try FileManager.default.createSymbolicLink(at: folder.appending(component: "link"), withDestinationURL: root)
    #expect(throws: (any Error).self) { try SkillImport.read(folder) }
    #expect(!SkillImport.validPath("../private") && !SkillImport.validPath("/absolute"))
    #expect(throws: (any Error).self) { try SkillImport(files: ["SKILL.md": Data(), "../a": Data()]) }
}

@Test func remoteSkillSourcesPreserveArchiveURLsAndResolveGitHubDirectories() throws {
    let zip = try SkillSource(" https://example.org/pkg.zip?version=2 ")
    #expect(zip.downloadURL.query == "version=2" && zip.repositoryPath == nil)
    let repo = try SkillSource("https://github.com/example/skills")
    #expect(repo.downloadURL.absoluteString == "https://api.github.com/repos/example/skills/zipball" && repo.repositoryPath == "")
    for suffix in ["tree/main/library/meeting", "blob/main/library/meeting/SKILL.md"] {
        let source = try SkillSource("https://github.com/example/skills/" + suffix)
        #expect(source.downloadURL.path == "/repos/example/skills/zipball/main")
        #expect(source.repositoryPath == "library/meeting")
    }
    for address in ["file:///tmp/a.zip", "http://example.org/pkg", "https://user:secret@example.org/pkg", "https://github.com/example/skills/blob/main/script.py"] {
        #expect(throws: (any Error).self) { try SkillSource(address) }
    }
}
