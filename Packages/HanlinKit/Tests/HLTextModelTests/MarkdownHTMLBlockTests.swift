import Testing
import HLTextModel

@Test func rawBlocksKeepBlankLinesAndMarkdownDelimitersLiteral() {
    let html = "<ScRiPt>\n\n> $$ignored$$\n~~~\n</SCRIPT>"
    #expect(MarkdownLaTeXParser.parseBlocks(html + "\ntext") == [.htmlLiteral(html), .markdown("text")])
}

@Test func commentAndCDATAEndOnTheirClosingLine() {
    for (open, close) in [("<!--", "-->"), ("<?", "?>"), ("<![CDATA[", "]]>")] {
        let html = open + "\n\n# literal\n" + close + " trailing"
        var stream = StreamingMarkdownDocument()
        for char in "before\n" + html + "\nafter" { stream.append(String(char)) }
        #expect(stream.blocks == [.markdown("before"), .htmlLiteral(html), .markdown("after")])
    }
}

@Test func blockTagsEndAtBlankLineEvenAfterClosingTag() {
    let html = "<div>\n</div>\nnot a markdown heading"
    let blocks = MarkdownLaTeXParser.parseBlocks("intro\n" + html + "\n\n*next*")
    #expect(blocks.first == .markdown("intro"))
    #expect(blocks.contains(.htmlLiteral(html)))
    #expect(blocks.last == .markdown("*next*"))
}

@Test func unresolvedImageLikeBracketsAndInlineCDATAStayLiteral() throws {
    for source in ["foo <![CDATA[>&<]]>", "![[foo]]"] {
        let paragraph = try #require(MarkdownParagraph(source))
        #expect(paragraph.runs.map(\.text).joined() == source)
    }
}
