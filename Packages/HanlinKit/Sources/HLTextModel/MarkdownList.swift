import Foundation

public struct MarkdownList: Equatable, Sendable {
    public struct Item: Equatable, Sendable {
        public let checked: Bool?
        public let blocks: [MarkdownLaTeXBlock]
    }
    public let start: Int?
    public let delimiter: Character
    public let loose: Bool
    public let items: [Item]
}

struct ListMarker {
    let start: Int?
    let delimiter: Character
    let contentIndent: Int
    let content: String
    let checked: Bool?

    init?(_ line: String) {
        let indent = line.prefix { $0 == " " }
        guard indent.count < 4 else { return nil }
        let body = line[indent.endIndex...]
        let digits = body.prefix { $0.isASCII && $0.isNumber }
        guard digits.count <= 9, let marker = body[digits.endIndex...].first else { return nil }
        if digits.isEmpty {
            guard "-*+".contains(marker) else { return nil }
            start = nil
        } else {
            guard marker == "." || marker == ")" else { return nil }
            start = Int(digits)
        }
        delimiter = marker
        let rest = body[body.index(after: digits.endIndex)...]
        let markerEnd = indent.count + digits.count + 1
        guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
        var column = markerEnd
        let padding = rest.prefix { $0 == " " || $0 == "\t" }
        for char in padding { column += char == "\t" ? 4 - column % 4 : 1 }
        var value = String(rest[padding.endIndex...])
        let spaces = column - markerEnd
        if value.isEmpty || spaces > 4 {
            contentIndent = markerEnd + 1
            if !value.isEmpty { value = String(repeating: " ", count: spaces - 1) + value }
        } else { contentIndent = column }
        if ["[ ]", "[x]", "[X]"].contains(String(value.prefix(3))),
           value.dropFirst(3).first?.isWhitespace == true {
            checked = value.prefix(3) != "[ ]"
            content = String(value.dropFirst(3).drop(while: \.isWhitespace))
        } else {
            checked = nil
            content = value
        }
    }

    static func stripIndent(_ line: String, columns: Int) -> String? {
        var cursor = line.startIndex
        var column = 0
        while column < columns, cursor < line.endIndex {
            switch line[cursor] {
            case " ": column += 1
            case "\t": column += 4 - column % 4
            default: return nil
            }
            line.formIndex(after: &cursor)
        }
        guard column >= columns else { return nil }
        return String(repeating: " ", count: column - columns) + line[cursor...]
    }
}
