import Foundation
import Testing
@testable import HLTextModel

@Test func forwardReferencesUseFirstMatchingDefinition() throws {
    let source = "请读[报告][KEY]。\n\n[key]: https://example.org/first\n[Key]: https://example.org/second"
    var stream = StreamingMarkdownDocument()
    for char in source { stream.append(String(char)) }
    #expect(stream.blocks == MarkdownLaTeXParser.parseBlocks(source))
    let refs = MarkdownReferences(in: stream.blocks)
    #expect(refs.visible(stream.blocks) == [.markdown("请读[报告][KEY]。")])
    let result = try #require(MarkdownParagraph("请读[报告][KEY]。", references: refs))
    #expect(result.runs.first { $0.text == "报告" }?.link?.path == "/first")
}

@Test func nestedMultilineDefinitionResolvesImageAndShortcutLink() throws {
    let source = "> [图]:\n> <https://example.org/picture.png>\n> '图片'\n\n查看[图]和![封面][图]"
    let refs = MarkdownReferences(in: MarkdownLaTeXParser.parseBlocks(source))
    let result = try #require(MarkdownParagraph("查看[图]和![封面][图]", references: refs))
    #expect(result.runs.first { $0.text == "图" }?.link?.path == "/picture.png")
    #expect(result.runs.compactMap(\.image).first?.alt == "封面")
    #expect(result.runs.compactMap(\.image).first?.url.path == "/picture.png")
}

@Test func codeAndMidParagraphDefinitionsDoNotLeakIntoDocument() throws {
    let source = "~~~\n[x]: https://example.org/private\n~~~\n前文\n[y]: https://example.org/other\n\n[x] [y]"
    let refs = MarkdownReferences(in: MarkdownLaTeXParser.parseBlocks(source))
    #expect(try #require(MarkdownParagraph("[x] [y]", references: refs)).runs.compactMap(\.link).isEmpty)
}

@Test func definitionDoesNotBecomePartOfFollowingSetextHeading() throws {
    let blocks = MarkdownLaTeXParser.parseBlocks("[id]: https://example.org\n标题\n===\n[id]")
    let refs = MarkdownReferences(in: blocks)
    #expect(refs.visible(blocks) == [.heading(.init(level: 1, source: "标题")), .markdown("[id]")])
    #expect(try #require(MarkdownParagraph("[id]", references: refs)).runs.first?.link?.host == "example.org")
}
