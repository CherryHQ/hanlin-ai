import Foundation

public struct FencedCode: Equatable, Sendable {
    public let language: String?
    public let text: String
}

struct CodeFence {
    let marker: Character
    let length: Int
    let indent: Int
    let info: Substring

    init?(_ line: Substring) {
        let spaces = line.prefix { $0 == " " }
        guard spaces.count <= 3 else { return nil }
        let body = line[spaces.endIndex...]
        guard let marker = body.first, marker == "`" || marker == "~" else { return nil }
        let run = body.prefix { $0 == marker }
        guard run.count >= 3 else { return nil }
        self.marker = marker
        length = run.count
        indent = spaces.count
        info = line[run.endIndex...]
    }

    var language: String? { info.split(whereSeparator: \.isWhitespace).first.map(String.init) }
    var canOpen: Bool { marker != "`" || !info.contains("`") }

    func closes(_ opening: Self) -> Bool {
        marker == opening.marker && length >= opening.length && info.allSatisfy { $0 == " " || $0 == "\t" }
    }
}

/// Index runs of backticks once so unmatched delimiters cannot cause repeated suffix scans.
struct CodeSpanIndex {
    private var closing: [String.Index: String.Index] = [:]

    init(_ source: String) {
        var nextByLength: [Int: String.Index] = [:]
        var end = source.endIndex
        while end > source.startIndex {
            var start = source.index(before: end)
            if source[start] == "`" {
                while start > source.startIndex, source[source.index(before: start)] == "`" { source.formIndex(before: &start) }
                let count = source.distance(from: start, to: end)
                if let next = nextByLength[count] { closing[start] = next }
                nextByLength[count] = end
            } else if source[start] == "\n" {
                var previous = start
                while previous > source.startIndex {
                    source.formIndex(before: &previous)
                    if source[previous] == "\n" { nextByLength.removeAll(); break }
                    if !source[previous].isWhitespace { break }
                }
            }
            end = start
        }
    }

    func end(in source: String, at index: String.Index) -> String.Index? {
        guard source[index] == "`", !isEscaped(source, at: index) else { return nil }
        return closing[index]
    }
}
