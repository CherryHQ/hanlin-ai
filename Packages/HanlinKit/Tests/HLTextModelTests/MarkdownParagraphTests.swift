import Foundation
import Testing
import HLTextModel

@Test func nativeParagraphRetainsInlineSemantics() throws {
    let paragraph = try #require(MarkdownParagraph("前 **粗体**、*强调*、`代码`、~~删除~~和[链接](https://example.org)。"))
    #expect(paragraph.runs.first { $0.text == "粗体" }?.intent.contains(.stronglyEmphasized) == true)
    #expect(paragraph.runs.first { $0.text == "强调" }?.intent.contains(.emphasized) == true)
    #expect(paragraph.runs.first { $0.text == "代码" }?.intent.contains(.code) == true)
    #expect(paragraph.runs.first { $0.text == "删除" }?.intent.contains(.strikethrough) == true)
    #expect(paragraph.runs.first { $0.text == "链接" }?.link?.absoluteString == "https://example.org")
}

@Test func softAndHardBreaksRemainDistinct() throws {
    let paragraph = try #require(MarkdownParagraph("a\nb  \nc"))
    #expect(paragraph.runs.map(\.text).joined() == "a b\nc")
}

@Test func unsupportedContentStaysOnRichBlockPath() {
    for source in ["    code", "a\n\nb", "# title"] {
        #expect(MarkdownParagraph(source) == nil)
    }
}

@Test func linkedAndAdjacentImagesKeepTheirURLsAndLabels() throws {
    let source = "看[![入口](https://example.org/pic)](https://example.org/page)![第二张](https://example.org/pic)结束"
    let paragraph = try #require(MarkdownParagraph(source))
    let images = paragraph.runs.filter { $0.image != nil }
    #expect(images.map(\.text) == ["入口", "第二张"])
    #expect(images[0].link?.path == "/page")
    #expect(images[0].image?.url.path == "/pic")
    #expect(images[1].link == nil)
}

@Test func imageSyntaxInCodeRemainsLiteral() throws {
    let paragraph = try #require(MarkdownParagraph("`![code](a)` ![](https://example.org/real)"))
    #expect(paragraph.runs.first?.text == "![code](a)")
    #expect(paragraph.runs.compactMap(\.image).map(\.alt) == [""])
}

@Test func inlineHTMLBreaksAndOtherTagsRetainDisplaySemantics() throws {
    let paragraph = try #require(MarkdownParagraph("A<BR/><br class='small'> B<i>C</i>"))
    #expect(paragraph.runs.map(\.text).joined() == "A\n\nB<i>C</i>")
    let comment = try #require(MarkdownParagraph("A<!-- <br> -->B"))
    #expect(comment.runs.map(\.text).joined() == "A<!-- <br> -->B")
}

@Test func blockHTMLIsLiteralSource() throws {
    let source = "<div>\n![图](https://example.org/x.png)\n</div>"
    let block = try #require(MarkdownParagraph(source))
    #expect(block.runs.map(\.text).joined() == source)
    #expect(block.runs.compactMap(\.image).isEmpty)
}
