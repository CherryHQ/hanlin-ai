import Foundation

public struct MarkdownTable: Equatable, Sendable {
    public enum Alignment: Equatable, Sendable { case leading, center, trailing }
    public let header: [String]
    public let alignments: [Alignment]
    public let rows: [[String]]

    /// Only standalone table blocks are claimed here. Nested block containers retain their normal parser.
    init?(prefixOf lines: ArraySlice<String>) {
        guard lines.count >= 2, let first = lines.first else { return nil }
        let delimiter = lines[lines.startIndex + 1]
        guard delimiter.contains("-"), first.contains("|") || delimiter.contains("|"),
              !Self.startsOtherBlock(first), !delimiter.hasPrefix("    "), !delimiter.hasPrefix("\t") else { return nil }
        let header = Self.cells(first)
        let delimiters = Self.cells(delimiter)
        guard !header.isEmpty, header.count == delimiters.count else { return nil }
        var alignments: [Alignment] = []
        for cell in delimiters {
            let left = cell.hasPrefix(":"), right = cell.hasSuffix(":")
            let hyphens = cell.dropFirst(left ? 1 : 0).dropLast(right ? 1 : 0)
            guard !hyphens.isEmpty, hyphens.allSatisfy({ $0 == "-" }) else { return nil }
            alignments.append(right ? (left ? .center : .trailing) : .leading)
        }
        self.header = header
        self.alignments = alignments
        rows = lines.dropFirst(2).prefix { !Self.startsOtherBlock($0) }.map { Array(Self.cells($0).prefix(header.count)) }
    }

    static func startsContainer(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " })
        if trimmed.hasPrefix(">") { return true }
        let token = trimmed.prefix { !$0.isWhitespace }
        if ["*", "+", "-"].contains(String(token)) { return true }
        guard token.last == "." || token.last == ")" else { return false }
        let number = token.dropLast()
        return (1...9).contains(number.count) && number.allSatisfy(\.isNumber)
    }

    private static func startsOtherBlock(_ line: String) -> Bool {
        let trimmed = line.drop(while: { $0 == " " })
        if line.hasPrefix("    ") || line.hasPrefix("\t") || startsContainer(line) { return true }
        if MarkdownHTMLBlock.starts(line, paragraphOpen: true) { return true }
        let token = trimmed.prefix { !$0.isWhitespace }
        if token.count <= 6, !token.isEmpty, token.allSatisfy({ $0 == "#" }) { return true }
        // A thematic break following a table starts a new block.
        let marks = trimmed.filter { !$0.isWhitespace }
        if marks.count >= 3, let first = marks.first, "*-_".contains(first), marks.allSatisfy({ $0 == first }) { return true }
        return false
    }

    private static func cells(_ line: String) -> [String] {
        let source = line.trimmingCharacters(in: .whitespaces)
        var cells: [String] = []
        var value = ""
        var lastWasSeparator = false
        var backslashes = 0
        for char in source {
            if char == "|", backslashes.isMultiple(of: 2) {
                cells.append(value.trimmingCharacters(in: .whitespaces))
                value = ""
                lastWasSeparator = true
            } else {
                if char == "|" { value.removeLast() }
                value.append(char)
                lastWasSeparator = false
            }
            backslashes = char == "\\" ? backslashes + 1 : 0
        }
        if !lastWasSeparator { cells.append(value.trimmingCharacters(in: .whitespaces)) }
        if source.first == "|", !cells.isEmpty { cells.removeFirst() }
        return cells
    }
}
