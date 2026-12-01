import Foundation

/// Commits complete fence lines once and leaves the last line provisional until the next chunk.
public struct StreamingMarkdownDocument {
    private var settled: [MarkdownLaTeXBlock] = []
    private var prose = ""
    private var hasProseContent = false
    private var mayContainDisplayMath = false
    private var code = ""
    private var indentedCode: String?
    private var pendingCodeBlanks = ""
    private var opening: CodeFence?
    private var pendingLine = ""
    private var afterCR = false
    private let containerDepth: Int
    private indirect enum QuoteState { case open(StreamingMarkdownDocument) }
    private var quote: QuoteState?
    private var paragraphOpen = false
    private var enclosingContainer = false
    private var htmlEnd: MarkdownHTMLBlock.End?
    private var htmlLines: [String] = []

    private struct ActiveList {
        let first: ListMarker
        var marker: ListMarker
        var child: StreamingMarkdownDocument
        var items: [MarkdownList.Item] = []
        var pendingBlank = false
        var loose = false

        mutating func finishItem() {
            items.append(.init(checked: marker.checked, blocks: child.blocks))
        }

        mutating func finish() -> MarkdownLaTeXBlock {
            finishItem()
            return .list(MarkdownList(start: first.start, delimiter: first.delimiter, loose: loose, items: items))
        }
    }
    private indirect enum ListState { case active(ActiveList) }
    private var list: ListState?

    public init() { containerDepth = 0 }
    private init(containerDepth: Int) { self.containerDepth = containerDepth }

    public mutating func append(_ fragment: String) {
        let scalars = fragment.unicodeScalars
        var start = scalars.startIndex
        var cursor = start
        while cursor != scalars.endIndex {
            let value = scalars[cursor].value
            let next = scalars.index(after: cursor)
            if value == 10 || value == 13 {
                pendingLine.unicodeScalars.append(contentsOf: scalars[start..<cursor])
                if !(afterCR && value == 10) {
                    consumeLine(pendingLine, terminated: true)
                    pendingLine = ""
                }
                start = next
            }
            afterCR = value == 13
            cursor = next
        }
        pendingLine.unicodeScalars.append(contentsOf: scalars[start...])
    }

    /// A provisional closing fence can become ordinary code when the next token arrives.
    public var blocks: [MarkdownLaTeXBlock] {
        var preview = self
        if !pendingLine.isEmpty { preview.consumeLine(pendingLine, terminated: false) }
        preview.commitHTML()
        preview.commitIndentedCode()
        preview.commitQuote()
        if case .active(var active) = preview.list { preview.settled.append(active.finish()) }
        if let opening = preview.opening {
            preview.settled.append(.code(FencedCode(language: opening.language, text: preview.code)))
        } else {
            MarkdownLaTeXParser.appendProse(preview.prose, to: &preview.settled)
        }
        return preview.settled
    }

    private mutating func consumeLine(_ line: String, terminated: Bool) {
        if let htmlEnd {
            if htmlEnd == .blank && htmlEnd.matches(line) {
                commitHTML()
            } else {
                htmlLines.append(line)
                if htmlEnd.matches(line) { commitHTML() }
                return
            }
        }
        if indentedCode != nil {
            let content = ListMarker.stripIndent(line, columns: 4)
            if line.allSatisfy(\.isWhitespace) {
                pendingCodeBlanks += (content ?? "") + "\n"
                return
            }
            if let content {
                indentedCode?.append(contentsOf: pendingCodeBlanks + content + "\n")
                pendingCodeBlanks = ""
                return
            }
            commitIndentedCode()
        }
        let marker = ListMarker(line)
        if case .active(var active) = list {
            list = nil
            if line.allSatisfy(\.isWhitespace) {
                active.pendingBlank = true
                active.child.consumeLine("", terminated: terminated)
            } else if let content = ListMarker.stripIndent(line, columns: active.marker.contentIndent) {
                if active.pendingBlank && active.marker.content.isEmpty && active.child.blocks.isEmpty {
                    settled.append(active.finish())
                    consumeLine(line, terminated: terminated)
                    return
                }
                if active.pendingBlank && !active.child.continuesNestedBlock(content) { active.loose = true }
                active.child.consumeLine(content, terminated: terminated)
                active.pendingBlank = false
            } else if let marker, marker.delimiter == active.first.delimiter, !MarkdownHeading.isThematicBreak(line) {
                active.finishItem()
                active.marker = marker
                active.child = StreamingMarkdownDocument(containerDepth: containerDepth + 1)
                active.child.consumeLine(marker.content, terminated: terminated)
                active.loose = active.loose || active.pendingBlank
                active.pendingBlank = false
            } else if !active.pendingBlank && active.child.acceptsContinuation(line) {
                active.child.consumeLine(line, terminated: terminated)
            } else {
                settled.append(active.finish())
                consumeLine(line, terminated: terminated)
                return
            }
            list = .active(active)
            return
        }
        if opening == nil {
            let indent = line.prefix { $0 == " " }
            let body = line[indent.endIndex...]
            if containerDepth < 32, !mayContainDisplayMath, indent.count <= 3, body.first == ">",
               !(enclosingContainer && !indent.isEmpty) {
                var inner: StreamingMarkdownDocument
                if case .open(let current) = quote {
                    inner = current
                    quote = nil
                }
                else {
                    commitProse()
                    inner = StreamingMarkdownDocument(containerDepth: containerDepth + 1)
                }
                let rest = body.dropFirst()
                var content = rest.first == " " || rest.first == "\t" ? String(rest.dropFirst()) : String(rest)
                if rest.first == "\t" {
                    let remaining = (4 - ((indent.count + 1) % 4)) - 1
                    content = String(repeating: " ", count: remaining) + content
                }
                inner.consumeLine(content, terminated: terminated)
                quote = .open(inner)
                return
            }
            if case .open(var inner) = quote, inner.acceptsContinuation(line) {
                quote = nil
                inner.consumeLine(line, terminated: terminated)
                quote = .open(inner)
                return
            }
            commitQuote()
            if !mayContainDisplayMath, let end = MarkdownHTMLBlock.end(for: line, paragraphOpen: paragraphOpen) {
                commitProse()
                htmlEnd = end
                htmlLines = [line]
                if end.matches(line) { commitHTML() }
                return
            }
            if !paragraphOpen, !mayContainDisplayMath,
               !line.allSatisfy(\.isWhitespace), let content = ListMarker.stripIndent(line, columns: 4) {
                commitProse()
                indentedCode = content + "\n"
                return
            }
            if containerDepth < 32, let marker, !mayContainDisplayMath,
               !MarkdownHeading.isThematicBreak(line), !isTableDelimiter(line),
               !paragraphOpen || (!marker.content.isEmpty && (marker.start == nil || marker.start == 1)) {
                commitProse()
                var child = StreamingMarkdownDocument(containerDepth: containerDepth + 1)
                child.consumeLine(marker.content, terminated: terminated)
                list = .active(ActiveList(first: marker, marker: marker, child: child))
                return
            }
        }
        let fence = CodeFence(line[...])
        if let opening {
            if fence?.closes(opening) == true {
                if opening.language?.lowercased() == "chart", let chart = MarkdownChart(json: code) {
                    settled.append(.chart(chart))
                } else {
                    settled.append(.code(FencedCode(language: opening.language, text: code)))
                }
                self.opening = nil
                code = ""
            } else {
                let stripped = line.prefix(opening.indent).prefix { $0 == " " }
                code.append(contentsOf: line[stripped.endIndex...])
                if terminated { code.append("\n") }
            }
        } else if let fence, fence.canOpen {
            commitProse()
            self.opening = fence
        } else {
            if line.allSatisfy(\.isWhitespace) {
                // Display formulas may span blank lines. Keep those paragraphs together.
                if hasProseContent && !mayContainDisplayMath { commitProse() }
                paragraphOpen = false
            } else {
                if !hasProseContent { enclosingContainer = MarkdownTable.startsContainer(line) }
                let indented = line.hasPrefix("    ") || line.hasPrefix("\t")
                paragraphOpen = (paragraphOpen || !indented) && MarkdownHeading.atx(line) == nil &&
                    !MarkdownHeading.isThematicBreak(line) && MarkdownHeading.underline(line) == nil &&
                    !MarkdownHTMLBlock.starts(line, paragraphOpen: paragraphOpen)
                hasProseContent = true
                if line.contains("$$") || line.contains("\\[") { mayContainDisplayMath = true }
            }
            prose += line
            if terminated { prose.append("\n") }
        }
    }

    private mutating func commitHTML() {
        guard htmlEnd != nil else { return }
        settled.append(.htmlLiteral(htmlLines.joined(separator: "\n")))
        htmlLines = []
        htmlEnd = nil
    }

    private mutating func commitIndentedCode() {
        guard let text = indentedCode else { return }
        settled.append(.code(FencedCode(language: nil, text: text)))
        indentedCode = nil
        pendingCodeBlanks = ""
    }

    private func continuesNestedBlock(_ line: String) -> Bool {
        if opening != nil || indentedCode != nil || htmlEnd != nil { return true }
        guard case .active(let nested) = list else { return false }
        return ListMarker.stripIndent(line, columns: nested.marker.contentIndent) != nil ||
            ListMarker(line)?.delimiter == nested.first.delimiter
    }

    private func isTableDelimiter(_ line: String) -> Bool {
        guard line.contains("|"), line.allSatisfy({ "-:|".contains($0) || $0.isWhitespace }),
              prose.last == "\n" else { return false }
        let previous = prose.dropLast()
        let header = previous.lastIndex(of: "\n").map { previous[previous.index(after: $0)...] } ?? previous
        return MarkdownTable(prefixOf: [String(header), line][...]) != nil
    }

    private func acceptsContinuation(_ line: String) -> Bool {
        if case .open(let nested) = quote { return nested.acceptsContinuation(line) }
        if case .active(let active) = list { return !active.pendingBlank && active.child.acceptsContinuation(line) }
        guard opening == nil, paragraphOpen, !line.allSatisfy(\.isWhitespace) else { return false }
        if line.hasPrefix("    ") || line.hasPrefix("\t") { return true }
        return CodeFence(line[...])?.canOpen != true && MarkdownHeading.atx(line) == nil &&
            !MarkdownHeading.isThematicBreak(line) && !MarkdownTable.startsContainer(line) &&
            !MarkdownHTMLBlock.starts(line, paragraphOpen: true)
    }

    private mutating func commitQuote() {
        guard case .open(let inner) = quote else { return }
        settled.append(.quote(inner.blocks))
        quote = nil
        paragraphOpen = false
    }

    private mutating func commitProse() {
        MarkdownLaTeXParser.appendProse(prose, to: &settled)
        prose = ""
        hasProseContent = false
        mayContainDisplayMath = false
        paragraphOpen = false
        enclosingContainer = false
    }

}
