import Testing
@testable import HLTextModel

@Test func orderedListsPreserveStartAndGroupByDelimiter() {
    let blocks = MarkdownLaTeXParser.parseBlocks("7) 七\n9) 八\n1. 新列表")
    guard blocks.count == 2, case .list(let first) = blocks[0], case .list(let second) = blocks[1] else {
        Issue.record("Expected two ordered lists"); return
    }
    #expect(first.start == 7 && first.delimiter == ")")
    #expect(first.items.map(\.blocks) == [[.markdown("七")], [.markdown("八")]])
    #expect(second.start == 1 && second.delimiter == ".")
}

@Test func taskItemsCanContainNestedListsAndQuotedContent() {
    let source = "- [x] 已完成\n  - 子项\n- [ ] 待确认\n  > 引用"
    var stream = StreamingMarkdownDocument()
    for scalar in source.unicodeScalars { stream.append(String(scalar)); _ = stream.blocks }
    #expect(stream.blocks == MarkdownLaTeXParser.parseBlocks(source))
    guard case .list(let list) = stream.blocks.first else { Issue.record("Expected task list"); return }
    #expect(list.items.map(\.checked) == [true, false])
    #expect(list.items[1].blocks.last == .quote([.markdown("引用")]))
    guard case .list(let nested) = list.items[0].blocks.last else { Issue.record("Expected nested list"); return }
    #expect(nested.items[0].blocks == [.markdown("子项")])
}

@Test func blankLineAllowsSecondParagraphAndSeparatesOutsideText() {
    let blocks = MarkdownLaTeXParser.parseBlocks("- 一\n续行\n\n  二\n\n- 三\n\n尾段")
    guard case .list(let list) = blocks.first else { Issue.record("Expected list"); return }
    #expect(list.loose)
    #expect(list.items[0].blocks == [.markdown("一\n续行"), .spacer(1), .markdown("二")])
    #expect(blocks.last == .markdown("尾段"))
}

@Test func orderedMarkerMustStartAtOneToInterruptAParagraph() {
    #expect(MarkdownLaTeXParser.parseBlocks("段落\n2. 续行") == [.markdown("段落\n2. 续行")])
    #expect(MarkdownLaTeXParser.parseBlocks("段落\n-") == [.heading(.init(level: 2, source: "段落"))])
}

@Test func blankInsideFencedCodeDoesNotLoosenOuterList() {
    let blocks = MarkdownLaTeXParser.parseBlocks("- a\n- ~~~\n  b\n\n  ~~~\n- c")
    guard case .list(let list) = blocks.first else { Issue.record("Expected list"); return }
    #expect(!list.loose)
    #expect(list.items[1].blocks == [.code(.init(language: nil, text: "b\n\n"))])
}

@Test func emptyMarkerWithBlankLineEndsBeforeIndentedParagraph() {
    let blocks = MarkdownLaTeXParser.parseBlocks("-\n\n  foo")
    guard case .list(let list) = blocks.first else { Issue.record("Expected list"); return }
    #expect(list.items[0].blocks.isEmpty)
    #expect(blocks.last == .markdown("  foo"))
}
