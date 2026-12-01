import Testing
import HLTextModel

@Test func codeFenceProtectsDollarDelimiters() {
    let blocks = MarkdownLaTeXParser.parseBlocks("```python\nprint('$$')\n```\n$$a+b$$")
    #expect(blocks.contains(.latexBlock("a+b")))
    #expect(blocks.contains { if case .code(let code) = $0 { return code.text.contains("print('$$')") }; return false })
}

@Test func windowsLineEndingsMatchUnix() {
    let source = "第一段 $x$\n\n第二段"
    #expect(MarkdownLaTeXParser.parseBlocks(source) == MarkdownLaTeXParser.parseBlocks(source.replacingOccurrences(of: "\n", with: "\r\n")))
}

@Test func closingFenceAllowsOnlyTrailingWhitespace() throws {
    let source = "  ~~~~swift extra\r\n  let x = 1\r\n  ~~~~not a closer\r\n~~~\r\n  $$literal$$\r\n ~~~~~ \t\r\n$$math$$"
    let blocks = MarkdownLaTeXParser.parseBlocks(source)
    guard case .code(let block) = blocks.first else {
        Issue.record("Expected fenced source code")
        return
    }
    #expect(block.language == "swift")
    #expect(block.text == "let x = 1\n~~~~not a closer\n~~~\n$$literal$$\n")
    #expect(blocks.last == .latexBlock("math"))
}

@Test func openFenceConsumesRemainingSourceLiterally() {
    let blocks = MarkdownLaTeXParser.parseBlocks("prefix\n```python\n$x$\n  print(x)")
    #expect(blocks.count == 2)
    guard case .code(let code) = blocks.last else {
        Issue.record("Expected an unfinished fence")
        return
    }
    #expect(code.text == "$x$\n  print(x)")
}

@Test func inlineCodeRequiresEqualBacktickRuns() {
    let blocks = MarkdownLaTeXParser.parseBlocks("Read ``a ``` $literal$ $$also literal$$`` then $math$.")
    guard case .paragraph(let paragraph) = blocks.first else {
        Issue.record("Expected mixed inline content")
        return
    }
    #expect(paragraph.inlineMath == ["math"])
    #expect(blocks.count == 1)
}

@Test func unmatchedBacktickCannotHideFollowingFence() {
    let blocks = MarkdownLaTeXParser.parseBlocks("Before `\n~~~txt\n` $$literal$$\n~~~\n$$math$$")
    #expect(blocks.contains { if case .code = $0 { return true }; return false })
    #expect(blocks.last == .latexBlock("math"))
}

@Test func intermediateSnapshotsMatchBatchAtEveryScalarSplit() {
    let source = "中文 e\u{301} $x$\r\n  ~~~python\r\n  print('👩‍💻 $$')\n  ~~~maybe\n ~~~\t\n\\[ z \\]"
    let scalars = Array(source.unicodeScalars)
    var stream = StreamingMarkdownDocument()
    var prefix = ""
    for scalar in scalars {
        let chunk = String(scalar)
        prefix += chunk
        stream.append(chunk)
        #expect(stream.blocks == MarkdownLaTeXParser.parseBlocks(prefix))
    }
    for boundary in 0...scalars.count {
        var split = StreamingMarkdownDocument()
        split.append(String(String.UnicodeScalarView(scalars[..<boundary])))
        _ = split.blocks
        split.append(String(String.UnicodeScalarView(scalars[boundary...])))
        #expect(split.blocks == stream.blocks)
    }
}

@Test func provisionalClosingFenceMayBecomeCodeAgain() {
    var stream = StreamingMarkdownDocument()
    stream.append("~~~js\nlet a = 1\n~~~")
    #expect(stream.blocks.count == 1)
    stream.append("continued\n~~~\nafter")
    guard case .code(let code) = stream.blocks.first else {
        Issue.record("Expected fenced code"); return
    }
    #expect(code.text == "let a = 1\n~~~continued\n")
    #expect(stream.blocks.last == .markdown("after"))
}

@Test func incrementalParagraphsRetainSpacingAndMultilineDisplayMath() {
    var stream = StreamingMarkdownDocument()
    for chunk in ["first\n", "\n\n", "second\n\n", "$$a\n", "\nb$$", "\n\nend"] { stream.append(chunk) }
    #expect(stream.blocks == [.markdown("first"), .spacer(2), .markdown("second"), .latexBlock("a\n\nb"), .spacer(2), .markdown("end")])
}

@Test func indentedCodePreservesInternalBlankLinesAndLiteralMarkup() {
    let input = "    # heading\n      \n\t$$literal$$\n    \n\n结束"
    var stream = StreamingMarkdownDocument()
    for char in input { stream.append(String(char)); _ = stream.blocks }
    #expect(stream.blocks == MarkdownLaTeXParser.parseBlocks(input))
    guard case .code(let code) = stream.blocks.first else { Issue.record("Missing indented code"); return }
    #expect(code.text == "# heading\n  \n$$literal$$\n")
    #expect(stream.blocks.last == .markdown("结束"))
}

@Test func indentedContinuationCannotInterruptParagraph() {
    #expect(MarkdownLaTeXParser.parseBlocks("正文\n    续行") == [.markdown("正文\n    续行")])
}
