import Foundation
import Testing
import HLTextModel

@Test func commentsAndStringsOwnTheirInnerTokens() {
    let code = "let 金额 = 0x2A // if true\nprint(\"return 12\")"
    var buffer = CodeHighlightBuffer()
    let tokens = buffer.update(code, language: "Swift").tokens
    #expect(tokens.map(\.kind) == [.keyword, .number, .comment, .string])
    #expect(tokens.map { (code as NSString).substring(with: $0.range) } == ["let", "0x2A", "// if true", "\"return 12\""])
}

@Test func partialMultilineTokensMatchFullHighlight() {
    for (lang, code) in [("js", "const x = `one\n👩‍💻two`; /* three\nfour */ return 10"),
                         ("python", "def f():\n  return \"\"\"one\ntwo\"\"\" # done"),
                         ("sql", "SELECT 'it''s fine' FROM rows -- where"),
                         ("lua", "local x = 12 --[[ a\nb ]]\nreturn x")] {
        var stream = CodeHighlightBuffer()
        var text = ""
        var highlighted: [CodeToken] = []
        for scalar in code.unicodeScalars {
            text.unicodeScalars.append(scalar)
            let patch = stream.update(text, language: lang)
            highlighted.removeAll { NSMaxRange($0.range) > patch.range.location }
            highlighted += patch.tokens
            var full = CodeHighlightBuffer()
            #expect(highlighted == full.update(text, language: lang).tokens)
        }
    }
}

@Test func languageChangeOrReplacementClearsOldStyle() {
    var buffer = CodeHighlightBuffer()
    _ = buffer.update("let x = 4\nlet y", language: "swift")
    let patch = buffer.update("let x = 4\nlet y", language: "plain")
    #expect(patch.range.location == 0)
    #expect(patch.tokens.isEmpty)
    #expect(buffer.update("SELECT 1", language: "sql").tokens.map(\.kind) == [.keyword, .number])
}

@Test func commonFenceLanguagesRecognizeRepresentativeKeywords() {
    let examples = ["swift": "actor", "py": "yield", "js": "const", "ts": "interface", "c": "typedef",
                    "cpp": "constexpr", "cs": "namespace", "java": "record", "kt": "suspend", "go": "defer",
                    "rs": "impl", "rb": "rescue", "php": "echo", "sh": "fi", "sql": "sElEcT", "json": "null",
                    "jsonc": "false", "yml": "TRUE", "toml": "true", "lua": "until", "r": "NA", "dart": "mixin"]
    for (language, keyword) in examples {
        var buffer = CodeHighlightBuffer()
        #expect(buffer.update(keyword, language: language).tokens.map(\.kind) == [.keyword])
    }
}
