import Foundation

public enum MarkdownLaTeXBlock: Equatable, Sendable {
    case markdown(String)
    case code(FencedCode)
    case chart(MarkdownChart)
    case table(MarkdownTable)
    case heading(MarkdownHeading)
    case quote([MarkdownLaTeXBlock])
    case list(MarkdownList)
    case referenceDefinition(String)
    case htmlLiteral(String)
    case thematicBreak
    case paragraph(InlineMathContent)
    case latexBlock(String)
    case spacer(Int)
}

public struct InlineMathContent: Equatable, Sendable {
    public let text: String
    public let inlineMath: [String]
    let tokenPrefix: String
    let tokenSuffix: String

    public func token(for index: Int) -> String {
        "\(tokenPrefix)\(index)\(tokenSuffix)"
    }
}

public enum MarkdownLaTeXParser {
    public static func parseBlocks(_ text: String) -> [MarkdownLaTeXBlock] {
        var document = StreamingMarkdownDocument()
        document.append(text)
        return document.blocks
    }

    static func appendProse(_ normalized: String, to blocks: inout [MarkdownLaTeXBlock]) {
        let spans = CodeSpanIndex(normalized)
        var buffer = ""
        var index = normalized.startIndex
        while index < normalized.endIndex {
            if let end = spans.end(in: normalized, at: index) {
                buffer.append(contentsOf: normalized[index..<end])
                index = end
                continue
            }

            if let blockDelimiter = blockMathDelimiter(in: normalized, at: index) {
                if let closeRange = findBlockClosing(in: normalized, from: index, delimiter: blockDelimiter) {
                    appendParagraphs(from: buffer, to: &blocks)
                    buffer = ""
                    let start = normalized.index(index, offsetBy: blockDelimiter.start.count)
                    let contentRange = start..<closeRange.lowerBound
                    let content = String(normalized[contentRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    blocks.append(.latexBlock(content))
                    index = closeRange.upperBound
                    continue
                } else {
                    buffer.append(contentsOf: blockDelimiter.start)
                    index = normalized.index(index, offsetBy: blockDelimiter.start.count)
                    continue
                }
            }

            buffer.append(normalized[index])
            index = normalized.index(after: index)
        }

        appendParagraphs(from: buffer, to: &blocks)
    }

    private static func appendParagraphs(from buffer: String, to blocks: inout [MarkdownLaTeXBlock]) {
        guard !buffer.isEmpty else { return }

        let lines = buffer.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var currentLines: [String] = []
        var blankCount = 0
        var hasContent = !blocks.isEmpty

        func flushCurrent() {
            var start = currentLines.startIndex
            var cursor = start
            while cursor < currentLines.endIndex {
                let line = currentLines[cursor]
                if cursor == start, line.drop(while: { $0 == " " }).first == "[" {
                    let tail = currentLines[cursor...].joined(separator: "\n")
                    if let range = MarkdownReferences.prefix(in: tail) {
                        let definition = tail[range]
                        blocks.append(.referenceDefinition(String(definition)))
                        cursor += definition.split(separator: "\n").count
                        start = cursor
                        continue
                    }
                }
                if let heading = MarkdownHeading.atx(line) {
                    appendText(currentLines[start..<cursor], to: &blocks)
                    blocks.append(.heading(heading))
                    cursor += 1
                    start = cursor
                } else if let level = MarkdownHeading.underline(line),
                          let heading = MarkdownHeading.setext(currentLines[start..<cursor], level: level) {
                    blocks.append(.heading(heading))
                    cursor += 1
                    start = cursor
                } else if MarkdownHeading.isThematicBreak(line) {
                    appendText(currentLines[start..<cursor], to: &blocks)
                    blocks.append(.thematicBreak)
                    cursor += 1
                    start = cursor
                } else if let table = MarkdownTable(prefixOf: currentLines[cursor...]) {
                    appendText(currentLines[start..<cursor], to: &blocks)
                    blocks.append(.table(table))
                    cursor += 2 + table.rows.count
                    start = cursor
                } else {
                    // Container continuations need their enclosing list or quote for correct layout.
                    if MarkdownTable.startsContainer(line) || MarkdownHTMLBlock.starts(line, paragraphOpen: cursor > start) { break }
                    cursor += 1
                }
            }
            appendText(currentLines[start...], to: &blocks)
            currentLines.removeAll()
            hasContent = true
        }

        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !currentLines.isEmpty {
                    flushCurrent()
                }
                if hasContent {
                    blankCount += 1
                }
                continue
            }

            if blankCount > 0 {
                blocks.append(.spacer(blankCount))
                blankCount = 0
            }

            currentLines.append(String(line))
        }

        if !currentLines.isEmpty {
            flushCurrent()
        }
    }

    private static func appendText(_ lines: ArraySlice<String>, to blocks: inout [MarkdownLaTeXBlock]) {
        guard !lines.isEmpty else { return }
        let source = lines.joined(separator: "\n")
        let content = InlineMathParser.parse(source)
        blocks.append(content.inlineMath.isEmpty ? .markdown(source) : .paragraph(content))
    }

    private struct BlockDelimiter {
        let start: String
        let end: String
    }

    private static func blockMathDelimiter(in text: String, at index: String.Index) -> BlockDelimiter? {
        if text[index] == "$" {
            let next = text.index(after: index)
            if next < text.endIndex, text[next] == "$", !isEscaped(text, at: index) {
                return BlockDelimiter(start: "$$", end: "$$")
            }
        }
        if text[index] == "\\", !isEscaped(text, at: index) {
            let next = text.index(after: index)
            if next < text.endIndex, text[next] == "[" {
                return BlockDelimiter(start: "\\[", end: "\\]")
            }
        }
        return nil
    }

    private static func findBlockClosing(
        in text: String,
        from index: String.Index,
        delimiter: BlockDelimiter
    ) -> Range<String.Index>? {
        var cursor = text.index(index, offsetBy: delimiter.start.count)
        while cursor < text.endIndex {
            if text[cursor...].hasPrefix(delimiter.end), !isEscaped(text, at: cursor) {
                let end = text.index(cursor, offsetBy: delimiter.end.count)
                return cursor..<end
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}

public enum InlineMathParser {
    public static func parse(_ text: String) -> InlineMathContent {
        let tokenPrefix = "@@LATEX_INLINE_TOKEN_\(text.hashValue)_"
        let tokenSuffix = "@@"
        var output = ""
        var inlineMath: [String] = []
        var index = text.startIndex

        let spans = CodeSpanIndex(text)
        while index < text.endIndex {
            if let end = spans.end(in: text, at: index) {
                output.append(contentsOf: text[index..<end])
                index = end
                continue
            }

            if text[index] == "\\", !isEscaped(text, at: index) {
                let next = text.index(after: index)
                if next < text.endIndex, text[next] == "(" {
                    if let closeIndex = findInlineEnd(in: text, from: text.index(after: next), delimiter: "\\)") {
                        let contentRange = text.index(index, offsetBy: 2)..<closeIndex
                        let content = String(text[contentRange])
                        if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            output.append(contentsOf: "\(tokenPrefix)\(inlineMath.count)\(tokenSuffix)")
                            inlineMath.append(content)
                            index = text.index(closeIndex, offsetBy: 2)
                            continue
                        }
                    }
                }
            }

            if text[index] == "$", !isEscaped(text, at: index) {
                let next = text.index(after: index)
                if next < text.endIndex, text[next] == "$" {
                    output.append("$$")
                    index = text.index(after: next)
                    continue
                }
                if next < text.endIndex, text[next].isWhitespaceOrNewline {
                    output.append("$")
                    index = next
                    continue
                }
                if let closeIndex = findInlineDollarEnd(in: text, from: next) {
                    let contentRange = next..<closeIndex
                    let content = String(text[contentRange])
                    if !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        output.append(contentsOf: "\(tokenPrefix)\(inlineMath.count)\(tokenSuffix)")
                        inlineMath.append(content)
                        index = text.index(after: closeIndex)
                        continue
                    }
                }
            }

            output.append(text[index])
            index = text.index(after: index)
        }

        return InlineMathContent(
            text: output,
            inlineMath: inlineMath,
            tokenPrefix: tokenPrefix,
            tokenSuffix: tokenSuffix
        )
    }

    private static func findInlineEnd(
        in text: String,
        from index: String.Index,
        delimiter: String
    ) -> String.Index? {
        var cursor = index
        while cursor < text.endIndex {
            if text[cursor...].hasPrefix(delimiter), !isEscaped(text, at: cursor) {
                return cursor
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private static func findInlineDollarEnd(in text: String, from index: String.Index) -> String.Index? {
        var cursor = index
        while cursor < text.endIndex {
            if text[cursor] == "$", !isEscaped(text, at: cursor) {
                let next = text.index(after: cursor)
                if next < text.endIndex, text[next] == "$" {
                    cursor = next
                    continue
                }
                let prev = text.index(before: cursor)
                if text[prev].isWhitespaceOrNewline {
                    cursor = next
                    continue
                }
                return cursor
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}

func isEscaped(_ text: String, at index: String.Index) -> Bool {
    guard index > text.startIndex else { return false }
    var cursor = text.index(before: index)
    var count = 0
    while true {
        if text[cursor] == "\\" {
            count += 1
            if cursor == text.startIndex { break }
            cursor = text.index(before: cursor)
        } else {
            break
        }
    }
    return count % 2 == 1
}

private extension Character {
    var isWhitespaceOrNewline: Bool {
        isWhitespace || isNewline
    }
}
