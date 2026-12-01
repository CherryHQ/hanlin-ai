import Testing
@testable import HLTextModel

@Test func atxClosingMarkersAndLiteralHashes() {
    for (source, level, title) in [
        ("   ## title ###  ", 2, "title"), ("# ###", 1, ""), ("######", 6, ""),
        ("## title###", 2, "title###"), ("# a \\###", 1, "a \\###"), ("#\t标题", 1, "标题")
    ] {
        #expect(MarkdownHeading.atx(source) == MarkdownHeading(level: level, source: title))
    }
    for source in ["#word", "####### title", "    # code", "\\# plain"] { #expect(MarkdownHeading.atx(source) == nil) }
}

@Test func headingsInterruptParagraphsAndRetainInlineSource() {
    let input = "正文\n## 价格 $x$ ##\n第一行\n 第二行\n---\n尾段"
    let expected: [MarkdownLaTeXBlock] = [.markdown("正文"), .heading(.init(level: 2, source: "价格 $x$")),
        .heading(.init(level: 2, source: "第一行\n第二行")), .markdown("尾段")]
    var stream = StreamingMarkdownDocument()
    for char in input { stream.append(String(char)) }
    #expect(stream.blocks == expected)
    #expect(MarkdownLaTeXParser.parseBlocks(input) == expected)
}

@Test func headingsInsideFencesAndQuotesKeepTheirContainer() {
    let blocks = MarkdownLaTeXParser.parseBlocks("~~~\n# code\n~~~\n> # quote")
    #expect(!blocks.contains { if case .heading = $0 { true } else { false } })
}

@Test func setextTakesPrecedenceOnlyAfterParagraph() {
    let blocks = MarkdownLaTeXParser.parseBlocks("---\nfirst\n---\nsecond\n===\n* * *")
    #expect(blocks == [.thematicBreak, .heading(.init(level: 2, source: "first")),
                       .heading(.init(level: 1, source: "second")), .thematicBreak])
    #expect(MarkdownLaTeXParser.parseBlocks("    ---") == [.code(.init(language: nil, text: "---\n"))])
}

@Test func htmlContentIsNotReclassifiedAsTopLevelHeadings() {
    let source = "<script>\n# code\n</script>"
    #expect(MarkdownLaTeXParser.parseBlocks(source) == [.htmlLiteral(source)])
}
