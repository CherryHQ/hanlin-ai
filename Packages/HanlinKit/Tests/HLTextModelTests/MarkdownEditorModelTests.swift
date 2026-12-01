import Foundation
import Testing
@testable import HLTextModel

@Test func editorHighlighterCoversBlocksInlinesAndSuppressesMarkdownInsideCodeFences() {
    let source = """
    # 标题 **加粗**
    > 引用 *斜体* `code` $x^2$
    - [x] 任务 [链接](https://example.com)
    ```swift
    # not a heading
    **not bold**
    ```
    $$
    E = mc^2
    $$
    ---
    """
    let ns = source as NSString
    let spans = MarkdownEditorHighlighter.highlight(source)

    func texts(for style: MarkdownHighlightStyle) -> [String] {
        spans.filter { $0.style == style }.map { ns.substring(with: $0.range) }
    }

    #expect(texts(for: .heading(1)) == ["标题 **加粗**"])
    #expect(texts(for: .bold) == ["加粗"])
    #expect(texts(for: .italic) == ["斜体"])
    #expect(texts(for: .inlineCode) == ["code"])
    #expect(texts(for: .inlineMath) == ["x^2"])
    #expect(texts(for: .blockquote) == ["引用 *斜体* `code` $x^2$"])
    #expect(texts(for: .listMarker) == ["- [x] "])
    #expect(texts(for: .linkText) == ["链接"])
    #expect(texts(for: .linkURL) == ["https://example.com"])
    #expect(texts(for: .codeFence) == ["```swift", "```"])
    #expect(texts(for: .codeBlock) == ["# not a heading", "**not bold**"])
    #expect(texts(for: .mathBlock) == ["E = mc^2"])
    #expect(texts(for: .thematicBreak) == ["---"])
}

@Test func editorHighlighterUsesValidUTF16RangesWithEmojiAndCJK() {
    let source = "🎉 **你好世界** `🚀`"
    let ns = source as NSString
    let spans = MarkdownEditorHighlighter.highlight(source)

    for span in spans {
        #expect(span.range.location >= 0)
        #expect(NSMaxRange(span.range) <= ns.length)
    }
    let boldTexts = spans.filter { $0.style == .bold }.map { ns.substring(with: $0.range) }
    let codeTexts = spans.filter { $0.style == .inlineCode }.map { ns.substring(with: $0.range) }
    #expect(boldTexts == ["你好世界"])
    #expect(codeTexts == ["🚀"])
}

@Test func editorTransformsToggleWrapCycleHeadingAndInsertFences() {
    let initial = "Hello world"
    let wordRange = NSRange(location: 6, length: 5)

    let bolded = MarkdownEditTransform.apply(.bold, to: initial, selection: wordRange)
    #expect(bolded.text == "Hello **world**")
    #expect(bolded.selection == NSRange(location: 8, length: 5))

    let unbolded = MarkdownEditTransform.apply(.bold, to: bolded.text, selection: bolded.selection)
    #expect(unbolded.text == initial)
    #expect(unbolded.selection == wordRange)

    let h1 = MarkdownEditTransform.apply(.heading, to: "Title", selection: NSRange(location: 5, length: 0))
    #expect(h1.text == "# Title")
    let h2 = MarkdownEditTransform.apply(.heading, to: h1.text, selection: h1.selection)
    #expect(h2.text == "## Title")
    let h3 = MarkdownEditTransform.apply(.heading, to: h2.text, selection: h2.selection)
    #expect(h3.text == "### Title")
    let plain = MarkdownEditTransform.apply(.heading, to: h3.text, selection: h3.selection)
    #expect(plain.text == "Title")

    let fenced = MarkdownEditTransform.apply(.codeBlock, to: "print(1)", selection: NSRange(location: 0, length: 8))
    #expect(fenced.text == "```\nprint(1)\n```")
    #expect((fenced.text as NSString).substring(with: fenced.selection) == "print(1)")
}

@Test func editorSmartReturnContinuesAndExitsListsAndQuotes() {
    let bullet = "- First"
    let nextBullet = MarkdownEditTransform.handleReturn(in: bullet, selection: NSRange(location: (bullet as NSString).length, length: 0))
    #expect(nextBullet?.text == "- First\n- ")
    #expect(nextBullet?.selection == NSRange(location: ("- First\n- " as NSString).length, length: 0))

    let exitBullet = MarkdownEditTransform.handleReturn(in: "- First\n- ", selection: NSRange(location: ("- First\n- " as NSString).length, length: 0))
    #expect(exitBullet?.text == "- First\n")

    let ordered = "1. Step one"
    let nextOrdered = MarkdownEditTransform.handleReturn(in: ordered, selection: NSRange(location: (ordered as NSString).length, length: 0))
    #expect(nextOrdered?.text == "1. Step one\n2. ")

    let task = "- [x] Done"
    let nextTask = MarkdownEditTransform.handleReturn(in: task, selection: NSRange(location: (task as NSString).length, length: 0))
    #expect(nextTask?.text == "- [x] Done\n- [ ] ")

    let quote = "> Note"
    let nextQuote = MarkdownEditTransform.handleReturn(in: quote, selection: NSRange(location: (quote as NSString).length, length: 0))
    #expect(nextQuote?.text == "> Note\n> ")

    let exitQuote = MarkdownEditTransform.handleReturn(in: "> ", selection: NSRange(location: 2, length: 0))
    #expect(exitQuote?.text == "")

    let plain = "Normal line"
    #expect(MarkdownEditTransform.handleReturn(in: plain, selection: NSRange(location: plain.count, length: 0)) == nil)
}
