import Foundation

/// Semantic style applied to a UTF-16 range in the live Markdown editor.
public enum MarkdownHighlightStyle: Equatable, Hashable, Sendable {
    case heading(Int)
    case syntaxMarker
    case bold
    case italic
    case strikethrough
    case inlineCode
    case codeFence
    case codeBlock
    case blockquote
    case listMarker
    case linkText
    case linkURL
    case mathBlock
    case inlineMath
    case thematicBreak
}

/// A UTF-16 range and its semantic Markdown highlight style.
public struct MarkdownHighlightSpan: Equatable, Sendable {
    public let range: NSRange
    public let style: MarkdownHighlightStyle

    public init(range: NSRange, style: MarkdownHighlightStyle) {
        self.range = range
        self.style = style
    }
}

/// Computes live syntax-highlighting spans over a Markdown document without altering text indices.
public enum MarkdownEditorHighlighter {
    public static func highlight(_ source: String) -> [MarkdownHighlightSpan] {
        guard !source.isEmpty else { return [] }
        let ns = source as NSString
        let totalLength = ns.length
        var spans: [MarkdownHighlightSpan] = []

        var fenceChar: unichar? = nil
        var fenceLength = 0
        var inMathBlock = false

        var cursor = 0
        while cursor < totalLength {
            let lineRange = ns.lineRange(for: NSRange(location: cursor, length: 0))
            let contentLength = trimmedLineLength(ns, lineRange: lineRange)
            let contentRange = NSRange(location: lineRange.location, length: contentLength)
            let line = ns.substring(with: contentRange)

            if let activeFence = fenceChar {
                if isClosingFence(line, char: activeFence, minLength: fenceLength) {
                    spans.append(MarkdownHighlightSpan(range: contentRange, style: .codeFence))
                    fenceChar = nil
                    fenceLength = 0
                } else if contentLength > 0 {
                    spans.append(MarkdownHighlightSpan(range: contentRange, style: .codeBlock))
                }
                cursor = NSMaxRange(lineRange)
                continue
            }

            if inMathBlock {
                if isMathFenceLine(line) {
                    spans.append(MarkdownHighlightSpan(range: contentRange, style: .syntaxMarker))
                    inMathBlock = false
                } else if contentLength > 0 {
                    spans.append(MarkdownHighlightSpan(range: contentRange, style: .mathBlock))
                }
                cursor = NSMaxRange(lineRange)
                continue
            }

            if let opening = parseOpeningFence(line) {
                fenceChar = opening.char
                fenceLength = opening.length
                spans.append(MarkdownHighlightSpan(range: contentRange, style: .codeFence))
                cursor = NSMaxRange(lineRange)
                continue
            }

            if isMathFenceLine(line) {
                inMathBlock = true
                spans.append(MarkdownHighlightSpan(range: contentRange, style: .syntaxMarker))
                cursor = NSMaxRange(lineRange)
                continue
            }

            if contentLength > 0 {
                highlightNormalLine(line, lineLocation: lineRange.location, into: &spans)
            }

            cursor = NSMaxRange(lineRange)
        }

        return spans
    }

    private static func trimmedLineLength(_ ns: NSString, lineRange: NSRange) -> Int {
        var length = lineRange.length
        while length > 0 {
            let ch = ns.character(at: lineRange.location + length - 1)
            if ch == 10 || ch == 13 { // \n or \r
                length -= 1
            } else {
                break
            }
        }
        return length
    }

    private static func parseOpeningFence(_ line: String) -> (char: unichar, length: Int)? {
        let trimmed = line.drop(while: { $0 == " " })
        let leadingSpaces = line.count - trimmed.count
        guard leadingSpaces <= 3, let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let runLength = trimmed.prefix(while: { $0 == first }).count
        guard runLength >= 3 else { return nil }
        let info = trimmed.dropFirst(runLength)
        if first == "`", info.contains("`") { return nil }
        let codeUnit: unichar = first == "`" ? 96 : 126
        return (codeUnit, runLength)
    }

    private static func isClosingFence(_ line: String, char: unichar, minLength: Int) -> Bool {
        let target: Character = char == 96 ? "`" : "~"
        let trimmed = line.drop(while: { $0 == " " })
        let leadingSpaces = line.count - trimmed.count
        guard leadingSpaces <= 3 else { return false }
        let runLength = trimmed.prefix(while: { $0 == target }).count
        guard runLength >= minLength else { return false }
        return trimmed.dropFirst(runLength).allSatisfy { $0 == " " || $0 == "\t" }
    }

    private static func isMathFenceLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed == "$$"
    }

    private static func highlightNormalLine(_ line: String, lineLocation: Int, into spans: inout [MarkdownHighlightSpan]) {
        let nsLine = line as NSString
        let fullRange = NSRange(location: 0, length: nsLine.length)

        // Single-line display math: $$ ... $$
        if let match = singleLineMathRegex.firstMatch(in: line, range: fullRange) {
            let openRange = match.range(at: 1)
            let bodyRange = match.range(at: 2)
            let closeRange = match.range(at: 3)
            spans.append(MarkdownHighlightSpan(range: offset(openRange, by: lineLocation), style: .syntaxMarker))
            if bodyRange.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(bodyRange, by: lineLocation), style: .mathBlock))
            }
            spans.append(MarkdownHighlightSpan(range: offset(closeRange, by: lineLocation), style: .syntaxMarker))
            return
        }

        // Thematic break: --- / *** / ___
        if thematicBreakRegex.firstMatch(in: line, range: fullRange) != nil {
            spans.append(MarkdownHighlightSpan(range: NSRange(location: lineLocation, length: nsLine.length), style: .thematicBreak))
            return
        }

        // ATX heading: # .. ######
        if let match = headingRegex.firstMatch(in: line, range: fullRange) {
            let markerRange = match.range(at: 1)
            let hashesRange = match.range(at: 2)
            let contentRange = match.range(at: 3)
            let level = hashesRange.length
            spans.append(MarkdownHighlightSpan(range: offset(markerRange, by: lineLocation), style: .syntaxMarker))
            if contentRange.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(contentRange, by: lineLocation), style: .heading(level)))
                highlightInlines(nsLine.substring(with: contentRange), baseLocation: lineLocation + contentRange.location, into: &spans)
            }
            return
        }

        // Blockquote: > ...
        if let match = blockquoteRegex.firstMatch(in: line, range: fullRange) {
            let markerRange = match.range(at: 1)
            let contentRange = match.range(at: 2)
            spans.append(MarkdownHighlightSpan(range: offset(markerRange, by: lineLocation), style: .syntaxMarker))
            if contentRange.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(contentRange, by: lineLocation), style: .blockquote))
                highlightInlines(nsLine.substring(with: contentRange), baseLocation: lineLocation + contentRange.location, into: &spans)
            }
            return
        }

        // List item (unordered, ordered, task list)
        if let match = listRegex.firstMatch(in: line, range: fullRange) {
            let markerRange = match.range(at: 1)
            let contentRange = match.range(at: 2)
            spans.append(MarkdownHighlightSpan(range: offset(markerRange, by: lineLocation), style: .listMarker))
            if contentRange.length > 0 {
                highlightInlines(nsLine.substring(with: contentRange), baseLocation: lineLocation + contentRange.location, into: &spans)
            }
            return
        }

        highlightInlines(line, baseLocation: lineLocation, into: &spans)
    }

    private static func highlightInlines(_ text: String, baseLocation: Int, into spans: inout [MarkdownHighlightSpan]) {
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        var protectedRanges: [NSRange] = []

        // 1. Inline code (`...`) takes precedence over other inline syntax.
        for match in inlineCodeRegex.matches(in: text, range: fullRange) {
            let open = match.range(at: 1)
            let body = match.range(at: 2)
            let close = match.range(at: 3)
            protectedRanges.append(match.range)
            spans.append(MarkdownHighlightSpan(range: offset(open, by: baseLocation), style: .syntaxMarker))
            if body.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(body, by: baseLocation), style: .inlineCode))
            }
            spans.append(MarkdownHighlightSpan(range: offset(close, by: baseLocation), style: .syntaxMarker))
        }

        // 2. Inline math ($...$)
        for match in inlineMathRegex.matches(in: text, range: fullRange) {
            guard !overlaps(match.range, with: protectedRanges) else { continue }
            let open = match.range(at: 1)
            let body = match.range(at: 2)
            let close = match.range(at: 3)
            protectedRanges.append(match.range)
            spans.append(MarkdownHighlightSpan(range: offset(open, by: baseLocation), style: .syntaxMarker))
            if body.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(body, by: baseLocation), style: .inlineMath))
            }
            spans.append(MarkdownHighlightSpan(range: offset(close, by: baseLocation), style: .syntaxMarker))
        }

        // 3. Links & images: [label](url) or ![alt](url)
        for match in linkRegex.matches(in: text, range: fullRange) {
            guard !overlaps(match.range, with: protectedRanges) else { continue }
            let openBracket = match.range(at: 1)
            let label = match.range(at: 2)
            let mid = match.range(at: 3)
            let url = match.range(at: 4)
            let closeParen = match.range(at: 5)
            protectedRanges.append(match.range)
            spans.append(MarkdownHighlightSpan(range: offset(openBracket, by: baseLocation), style: .syntaxMarker))
            if label.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(label, by: baseLocation), style: .linkText))
            }
            spans.append(MarkdownHighlightSpan(range: offset(mid, by: baseLocation), style: .syntaxMarker))
            if url.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(url, by: baseLocation), style: .linkURL))
            }
            spans.append(MarkdownHighlightSpan(range: offset(closeParen, by: baseLocation), style: .syntaxMarker))
        }

        // 4. Bold (**...** or __...__)
        var boldDelimiterRanges: [NSRange] = []
        for match in boldRegex.matches(in: text, range: fullRange) {
            guard !overlaps(match.range, with: protectedRanges) else { continue }
            let open = match.range(at: 1)
            let body = match.range(at: 2)
            let close = match.range(at: 3)
            boldDelimiterRanges.append(open)
            boldDelimiterRanges.append(close)
            spans.append(MarkdownHighlightSpan(range: offset(open, by: baseLocation), style: .syntaxMarker))
            if body.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(body, by: baseLocation), style: .bold))
            }
            spans.append(MarkdownHighlightSpan(range: offset(close, by: baseLocation), style: .syntaxMarker))
        }

        // 5. Italic (*...* or _..._)
        for match in italicRegex.matches(in: text, range: fullRange) {
            guard !overlaps(match.range, with: protectedRanges),
                  !overlaps(match.range(at: 1), with: boldDelimiterRanges),
                  !overlaps(match.range(at: 3), with: boldDelimiterRanges) else { continue }
            let open = match.range(at: 1)
            let body = match.range(at: 2)
            let close = match.range(at: 3)
            spans.append(MarkdownHighlightSpan(range: offset(open, by: baseLocation), style: .syntaxMarker))
            if body.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(body, by: baseLocation), style: .italic))
            }
            spans.append(MarkdownHighlightSpan(range: offset(close, by: baseLocation), style: .syntaxMarker))
        }

        // 6. Strikethrough (~~...~~)
        for match in strikeRegex.matches(in: text, range: fullRange) {
            guard !overlaps(match.range, with: protectedRanges) else { continue }
            let open = match.range(at: 1)
            let body = match.range(at: 2)
            let close = match.range(at: 3)
            spans.append(MarkdownHighlightSpan(range: offset(open, by: baseLocation), style: .syntaxMarker))
            if body.length > 0 {
                spans.append(MarkdownHighlightSpan(range: offset(body, by: baseLocation), style: .strikethrough))
            }
            spans.append(MarkdownHighlightSpan(range: offset(close, by: baseLocation), style: .syntaxMarker))
        }
    }

    private static func offset(_ range: NSRange, by delta: Int) -> NSRange {
        NSRange(location: range.location + delta, length: range.length)
    }

    private static func overlaps(_ range: NSRange, with others: [NSRange]) -> Bool {
        others.contains { NSIntersectionRange(range, $0).length > 0 }
    }

    private static let singleLineMathRegex = try! NSRegularExpression(pattern: #"^\s*(\$\$)(.+?)(\$\$)\s*$"#)
    private static let thematicBreakRegex = try! NSRegularExpression(pattern: #"^ {0,3}(?:(\*[ \t]*){3,}|(-[ \t]*){3,}|(_[ \t]*){3,})$"#)
    private static let headingRegex = try! NSRegularExpression(pattern: #"^ {0,3}((#{1,6})[ \t]+)(.*)$"#)
    private static let blockquoteRegex = try! NSRegularExpression(pattern: #"^( {0,3}>[ \t]?)(.*)$"#)
    private static let listRegex = try! NSRegularExpression(pattern: #"^([ \t]*(?:[-*+]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)(.*)$"#)
    private static let inlineCodeRegex = try! NSRegularExpression(pattern: #"(`+)([^`\n]+?)(\1)"#)
    private static let inlineMathRegex = try! NSRegularExpression(pattern: #"(?<!\$)(\$)(?!\s)([^\$\n]+?)(?<!\s)(\$)(?!\$)"#)
    private static let linkRegex = try! NSRegularExpression(pattern: #"(!?\[)([^\]\n]*)(\]\()([^)\n]*)(\))"#)
    private static let boldRegex = try! NSRegularExpression(pattern: #"(\*\*|__)(?=\S)(.+?)(?<=\S)(\1)"#)
    private static let italicRegex = try! NSRegularExpression(pattern: #"(?<!\*|_)(\*|_)(?=\S)(?!\1)(.+?)(?<=\S)(\1)(?!\*|_)"#)
    private static let strikeRegex = try! NSRegularExpression(pattern: #"(~~)(?=\S)(.+?)(?<=\S)(~~)"#)
}

/// Editing toolbar actions supported by HLEditor.
public enum MarkdownEditAction: Equatable, Hashable, Sendable {
    case bold
    case italic
    case inlineCode
    case strikethrough
    case heading
    case bulletList
    case numberedList
    case blockquote
    case codeBlock
    case mathBlock
}

/// Resulting Markdown text and UTF-16 selection after an editor transform.
public struct MarkdownEditResult: Equatable, Sendable {
    public let text: String
    public let selection: NSRange

    public init(text: String, selection: NSRange) {
        self.text = text
        self.selection = selection
    }
}

/// Pure-Swift Markdown editing transforms for toolbar actions and smart Return continuation.
public enum MarkdownEditTransform {
    public static func apply(_ action: MarkdownEditAction, to text: String, selection rawSelection: NSRange) -> MarkdownEditResult {
        let ns = text as NSString
        let selection = clamp(rawSelection, length: ns.length)

        switch action {
        case .bold:
            return toggleWrap(ns, selection: selection, delimiter: "**")
        case .italic:
            return toggleWrap(ns, selection: selection, delimiter: "*")
        case .inlineCode:
            return toggleWrap(ns, selection: selection, delimiter: "`")
        case .strikethrough:
            return toggleWrap(ns, selection: selection, delimiter: "~~")
        case .heading:
            return cycleHeading(ns, selection: selection)
        case .bulletList:
            return toggleLinePrefix(ns, selection: selection, prefix: "- ")
        case .numberedList:
            return toggleNumberedList(ns, selection: selection)
        case .blockquote:
            return toggleLinePrefix(ns, selection: selection, prefix: "> ")
        case .codeBlock:
            return insertBlockFence(ns, selection: selection, open: "```", close: "```")
        case .mathBlock:
            return insertBlockFence(ns, selection: selection, open: "$$", close: "$$")
        }
    }

    /// Handles pressing Return inside a list item or blockquote.
    /// Returns `nil` when normal newline insertion should proceed untouched.
    public static func handleReturn(in text: String, selection rawSelection: NSRange) -> MarkdownEditResult? {
        let ns = text as NSString
        let selection = clamp(rawSelection, length: ns.length)
        guard selection.length == 0 else { return nil }

        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let lineContentLength = trimmedLineLength(ns, lineRange: lineRange)
        let lineEnd = lineRange.location + lineContentLength
        let line = ns.substring(with: NSRange(location: lineRange.location, length: lineContentLength))
        let fullLineRange = NSRange(location: 0, length: (line as NSString).length)

        // Only trigger smart continuation when cursor is at or after the marker.
        if let match = taskListReturnRegex.firstMatch(in: line, range: fullLineRange) {
            let indent = (line as NSString).substring(with: match.range(at: 1))
            let bullet = (line as NSString).substring(with: match.range(at: 2))
            let markerLength = match.range(at: 3).location
            let body = (line as NSString).substring(with: match.range(at: 3))
            guard selection.location >= lineRange.location + markerLength else { return nil }
            if body.trimmingCharacters(in: .whitespaces).isEmpty && selection.location == lineEnd {
                let updated = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: lineContentLength), with: "")
                return MarkdownEditResult(text: updated, selection: NSRange(location: lineRange.location, length: 0))
            }
            let insertion = "\n\(indent)\(bullet) [ ] "
            let updated = ns.replacingCharacters(in: selection, with: insertion)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
        }

        if let match = unorderedListReturnRegex.firstMatch(in: line, range: fullLineRange) {
            let indent = (line as NSString).substring(with: match.range(at: 1))
            let bullet = (line as NSString).substring(with: match.range(at: 2))
            let markerLength = match.range(at: 3).location
            let body = (line as NSString).substring(with: match.range(at: 3))
            guard selection.location >= lineRange.location + markerLength else { return nil }
            if body.trimmingCharacters(in: .whitespaces).isEmpty && selection.location == lineEnd {
                let updated = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: lineContentLength), with: "")
                return MarkdownEditResult(text: updated, selection: NSRange(location: lineRange.location, length: 0))
            }
            let insertion = "\n\(indent)\(bullet) "
            let updated = ns.replacingCharacters(in: selection, with: insertion)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
        }

        if let match = orderedListReturnRegex.firstMatch(in: line, range: fullLineRange) {
            let indent = (line as NSString).substring(with: match.range(at: 1))
            let numberStr = (line as NSString).substring(with: match.range(at: 2))
            let punct = (line as NSString).substring(with: match.range(at: 3))
            let markerLength = match.range(at: 4).location
            let body = (line as NSString).substring(with: match.range(at: 4))
            guard selection.location >= lineRange.location + markerLength, let number = Int(numberStr) else { return nil }
            if body.trimmingCharacters(in: .whitespaces).isEmpty && selection.location == lineEnd {
                let updated = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: lineContentLength), with: "")
                return MarkdownEditResult(text: updated, selection: NSRange(location: lineRange.location, length: 0))
            }
            let insertion = "\n\(indent)\(number + 1)\(punct) "
            let updated = ns.replacingCharacters(in: selection, with: insertion)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
        }

        if let match = blockquoteReturnRegex.firstMatch(in: line, range: fullLineRange) {
            let prefix = (line as NSString).substring(with: match.range(at: 1))
            let body = (line as NSString).substring(with: match.range(at: 2))
            let markerLength = match.range(at: 2).location
            guard selection.location >= lineRange.location + markerLength else { return nil }
            if body.trimmingCharacters(in: .whitespaces).isEmpty && selection.location == lineEnd {
                let updated = ns.replacingCharacters(in: NSRange(location: lineRange.location, length: lineContentLength), with: "")
                return MarkdownEditResult(text: updated, selection: NSRange(location: lineRange.location, length: 0))
            }
            let insertion = "\n\(prefix)"
            let updated = ns.replacingCharacters(in: selection, with: insertion)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + (insertion as NSString).length, length: 0))
        }

        return nil
    }

    private static func toggleWrap(_ ns: NSString, selection: NSRange, delimiter: String) -> MarkdownEditResult {
        let delimLen = (delimiter as NSString).length
        // Unwrap if immediately surrounded by the same delimiter.
        if selection.location >= delimLen, NSMaxRange(selection) + delimLen <= ns.length {
            let before = ns.substring(with: NSRange(location: selection.location - delimLen, length: delimLen))
            let after = ns.substring(with: NSRange(location: NSMaxRange(selection), length: delimLen))
            if before == delimiter && after == delimiter {
                let outer = NSRange(location: selection.location - delimLen, length: selection.length + delimLen * 2)
                let inner = ns.substring(with: selection)
                let updated = ns.replacingCharacters(in: outer, with: inner)
                return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location - delimLen, length: selection.length))
            }
        }

        let selected = ns.substring(with: selection)
        let replacement = delimiter + selected + delimiter
        let updated = ns.replacingCharacters(in: selection, with: replacement)
        return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + delimLen, length: selection.length))
    }

    private static func cycleHeading(_ ns: NSString, selection: NSRange) -> MarkdownEditResult {
        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let contentLen = trimmedLineLength(ns, lineRange: lineRange)
        let contentRange = NSRange(location: lineRange.location, length: contentLen)
        let line = ns.substring(with: contentRange)
        let fullRange = NSRange(location: 0, length: (line as NSString).length)

        let replacement: String
        let delta: Int
        if let match = headingPrefixRegex.firstMatch(in: line, range: fullRange) {
            let hashes = match.range(at: 1).length
            let prefixLen = match.range(at: 0).length
            let rest = (line as NSString).substring(from: prefixLen)
            if hashes >= 3 {
                replacement = rest
                delta = -prefixLen
            } else {
                let nextPrefix = String(repeating: "#", count: hashes + 1) + " "
                replacement = nextPrefix + rest
                delta = (nextPrefix as NSString).length - prefixLen
            }
        } else {
            replacement = "# " + line
            delta = 2
        }

        let updated = ns.replacingCharacters(in: contentRange, with: replacement)
        let newLoc = max(lineRange.location, selection.location + delta)
        return MarkdownEditResult(text: updated, selection: NSRange(location: newLoc, length: selection.length))
    }

    private static func toggleLinePrefix(_ ns: NSString, selection: NSRange, prefix: String) -> MarkdownEditResult {
        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let contentLen = trimmedLineLength(ns, lineRange: lineRange)
        let contentRange = NSRange(location: lineRange.location, length: contentLen)
        let line = ns.substring(with: contentRange)
        let prefixLen = (prefix as NSString).length

        if line.hasPrefix(prefix) {
            let stripped = (line as NSString).substring(from: prefixLen)
            let updated = ns.replacingCharacters(in: contentRange, with: stripped)
            let newLoc = max(lineRange.location, selection.location - prefixLen)
            return MarkdownEditResult(text: updated, selection: NSRange(location: newLoc, length: selection.length))
        } else {
            let prefixed = prefix + line
            let updated = ns.replacingCharacters(in: contentRange, with: prefixed)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + prefixLen, length: selection.length))
        }
    }

    private static func toggleNumberedList(_ ns: NSString, selection: NSRange) -> MarkdownEditResult {
        let lineRange = ns.lineRange(for: NSRange(location: selection.location, length: 0))
        let contentLen = trimmedLineLength(ns, lineRange: lineRange)
        let contentRange = NSRange(location: lineRange.location, length: contentLen)
        let line = ns.substring(with: contentRange)
        let fullRange = NSRange(location: 0, length: (line as NSString).length)

        if let match = orderedPrefixRegex.firstMatch(in: line, range: fullRange) {
            let prefixLen = match.range.length
            let stripped = (line as NSString).substring(from: prefixLen)
            let updated = ns.replacingCharacters(in: contentRange, with: stripped)
            let newLoc = max(lineRange.location, selection.location - prefixLen)
            return MarkdownEditResult(text: updated, selection: NSRange(location: newLoc, length: selection.length))
        } else {
            let prefixed = "1. " + line
            let updated = ns.replacingCharacters(in: contentRange, with: prefixed)
            return MarkdownEditResult(text: updated, selection: NSRange(location: selection.location + 3, length: selection.length))
        }
    }

    private static func insertBlockFence(_ ns: NSString, selection: NSRange, open: String, close: String) -> MarkdownEditResult {
        let selected = ns.substring(with: selection)
        let needsLeadingNewline = selection.location > 0 && ns.character(at: selection.location - 1) != 10
        let needsTrailingNewline = NSMaxRange(selection) < ns.length && ns.character(at: NSMaxRange(selection)) != 10
        let lead = needsLeadingNewline ? "\n" : ""
        let trail = needsTrailingNewline ? "\n" : ""
        let prefix = "\(lead)\(open)\n"
        let replacement = "\(prefix)\(selected)\n\(close)\(trail)"
        let updated = ns.replacingCharacters(in: selection, with: replacement)
        let cursorLoc = selection.location + (prefix as NSString).length
        return MarkdownEditResult(text: updated, selection: NSRange(location: cursorLoc, length: (selected as NSString).length))
    }

    private static func clamp(_ range: NSRange, length: Int) -> NSRange {
        let loc = max(0, min(range.location, length))
        let len = max(0, min(range.length, length - loc))
        return NSRange(location: loc, length: len)
    }

    private static func trimmedLineLength(_ ns: NSString, lineRange: NSRange) -> Int {
        var length = lineRange.length
        while length > 0 {
            let ch = ns.character(at: lineRange.location + length - 1)
            if ch == 10 || ch == 13 { length -= 1 } else { break }
        }
        return length
    }

    private static let headingPrefixRegex = try! NSRegularExpression(pattern: #"^(#{1,6})[ \t]+"#)
    private static let orderedPrefixRegex = try! NSRegularExpression(pattern: #"^\d+[.)][ \t]+"#)
    private static let taskListReturnRegex = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+])[ \t]+\[[ xX]\][ \t]+(.*)$"#)
    private static let unorderedListReturnRegex = try! NSRegularExpression(pattern: #"^([ \t]*)([-*+])[ \t]+(.*)$"#)
    private static let orderedListReturnRegex = try! NSRegularExpression(pattern: #"^([ \t]*)(\d+)([.)])[ \t]+(.*)$"#)
    private static let blockquoteReturnRegex = try! NSRegularExpression(pattern: #"^( {0,3}>[ \t]?)(.*)$"#)
}
