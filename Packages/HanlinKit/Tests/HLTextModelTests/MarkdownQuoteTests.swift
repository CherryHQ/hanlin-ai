import Testing
@testable import HLTextModel

@Test func nestedQuotesAndLazyContinuationPreserveHierarchy() {
    let markdown = "引言\n> 引用\n> > 内层\n续行\n\n# 结束"
    let expected: [MarkdownLaTeXBlock] = [.markdown("引言"), .quote([.markdown("引用"), .quote([.markdown("内层\n续行")])]),
        .spacer(1), .heading(.init(level: 1, source: "结束"))]
    #expect(MarkdownLaTeXParser.parseBlocks(markdown) == expected)
}

@Test func unmarkedBlankLineSeparatesQuotes() {
    let blocks = MarkdownLaTeXParser.parseBlocks("> a\n>\n> b\n\n> c")
    #expect(blocks == [.quote([.markdown("a"), .spacer(1), .markdown("b")]), .quote([.markdown("c")])])
}

@Test func quoteEndsBeforeUnmarkedBlock() {
    #expect(MarkdownLaTeXParser.parseBlocks("> a\n***") == [.quote([.markdown("a")]), .thematicBreak])
    #expect(MarkdownLaTeXParser.parseBlocks("> # 标题\n正文") == [.quote([.heading(.init(level: 1, source: "标题"))]), .markdown("正文")])
}

@Test func streamedFencedQuoteTreatsMarkersAsCode() {
    let source = "> ~~~python\r\n> > literal\r\n> ~~~\r\n正文"
    var stream = StreamingMarkdownDocument()
    for scalar in source.unicodeScalars { stream.append(String(scalar)); _ = stream.blocks }
    #expect(stream.blocks == [.quote([.code(.init(language: "python", text: "> literal\n"))]), .markdown("正文")])
}
