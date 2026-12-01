import Foundation
import HLRuntime
import Testing

@Test @MainActor func skillScriptsReceiveLiteralArgumentsAndPackageResources() async throws {
    let argument = "中文 ' \" \n \\"
    let code = [
        "scripts/main.py": "import sys, helper\nfrom pathlib import Path\nprint(helper.read(), sys.argv[1], sep='|')",
        "scripts/helper.py": "def read():\n    return open('references/sample.txt').read()",
        "scripts/main.js": "console.log(skill.readText('references/sample.txt') + '|' + argv[1]);",
        "references/sample.txt": "fixture"
    ].mapValues { Data($0.utf8) }
    for path in ["scripts/main.py", "scripts/main.js"] {
        let invocation = try #require(SkillScript(path: path, arguments: [argument], files: code))
        let result = try await invocation.run()
        #expect(!result.isError && result.text == "fixture|" + argument, "\(result.text)")
    }
}

@Test func skillExecutionResolvesOnlyInstalledInterpretedFiles() {
    for path in ["SKILL.md", "scripts/tool.sh", "scripts/../outside.py", "scripts/missing.js"] {
        #expect(SkillScript(path: path, arguments: [], files: ["scripts/tool.sh": Data()]) == nil)
    }
    #expect(SkillScript(path: "scripts/test.js", arguments: [], files: ["scripts/test.js": Data(), "../other": Data()]) == nil)
}
