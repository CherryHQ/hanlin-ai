import Testing
import HLTextModel

@Test func tableAlignmentsAndEscapedPipes() throws {
    let source = #"""
    名称 | 数值 | 备注
    :--- | :---: | ---:
    A\|B | 12 | `x\|y`
    C | 7
    D | 9 | ok | dropped
    """#
    let blocks = MarkdownLaTeXParser.parseBlocks(source)
    #expect(blocks.count == 1)
    guard case .table(let table) = blocks.first else { Issue.record("Missing table"); return }
    #expect(table.header == ["名称", "数值", "备注"])
    #expect(table.alignments == [.leading, .center, .trailing])
    #expect(table.rows == [["A|B", "12", "`x|y`"], ["C", "7"], ["D", "9", "ok"]])
}

@Test func malformedDelimitersAndFencedSourceStayLiteral() {
    for source in ["a | b\n:-- | word", "a | b\n- | - | -", "~~~md\na|b\n-| -\n~~~"] {
        #expect(!MarkdownLaTeXParser.parseBlocks(source).contains { if case .table = $0 { true } else { false } })
    }
}

@Test func streamedTableConvergesWithWholeMessage() {
    let input = "| 列 | 内容 |\r\n| - | :-: |\r\n| 文本 | $x$ |\n\n后续正文"
    var document = StreamingMarkdownDocument()
    for scalar in input.unicodeScalars { document.append(String(scalar)); _ = document.blocks }
    #expect(document.blocks == MarkdownLaTeXParser.parseBlocks(input))
    guard case .table(let table) = document.blocks.first else { Issue.record("Missing streaming table"); return }
    #expect(table.rows == [["文本", "$x$"]])
    #expect(document.blocks.last == .markdown("后续正文"))
}

@Test func adjacentParagraphAndBlockQuoteKeepTheirOwnBlocks() {
    let blocks = MarkdownLaTeXParser.parseBlocks("第一段\n第二行\n| A | B |\n| - | - |\n| 一 | 二 |\n> 最后引用")
    #expect(blocks.count == 3)
    #expect(blocks.first == .markdown("第一段\n第二行"))
    #expect(blocks.last == .quote([.markdown("最后引用")]))
    guard case .table(let table) = blocks.dropFirst().first else { Issue.record("Missing table"); return }
    #expect(table.rows == [["一", "二"]])
}

@Test func rowWithoutPipesContinuesUntilBlankLine() {
    let blocks = MarkdownLaTeXParser.parseBlocks("A | B\n- | -\nx\n\nend")
    guard case .table(let table) = blocks.first else { Issue.record("Missing table"); return }
    #expect(table.rows == [["x"]])
    #expect(blocks.last == .markdown("end"))
}

@Test func listContinuationDoesNotBecomeTopLevelTable() {
    let blocks = MarkdownLaTeXParser.parseBlocks("- 列表\n  | A | B |\n  | - | - |\n  | 1 | 2 |")
    #expect(blocks.count == 1)
    #expect(!blocks.contains { if case .table = $0 { true } else { false } })
}
