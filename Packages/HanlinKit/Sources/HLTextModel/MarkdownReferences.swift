import Foundation

/// Definitions are document-wide, including definitions inside lists and block quotes.
public struct MarkdownReferences: Equatable, Sendable {
    private let definitions: String

    public init(in blocks: [MarkdownLaTeXBlock] = []) {
        var entries: [String] = []
        func collect(_ blocks: [MarkdownLaTeXBlock]) {
            for block in blocks {
                switch block {
                case .referenceDefinition(let source): entries.append(source)
                case .quote(let children): collect(children)
                case .list(let list): for item in list.items { collect(item.blocks) }
                default: break
                }
            }
        }
        collect(blocks)
        definitions = entries.joined(separator: "\n\n")
    }

    public func includingDefinitions(_ source: String) -> String {
        guard !definitions.isEmpty, source.contains("[") else { return source }
        return source + "\n\n" + definitions
    }

    public func inlineText(_ source: String) -> AttributedString {
        if !definitions.isEmpty, source.contains("["),
           let resolved = try? AttributedString(markdown: includingDefinitions(source)) { return resolved }
        return (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(source)
    }

    public func visible(_ blocks: [MarkdownLaTeXBlock]) -> [MarkdownLaTeXBlock] {
        guard !definitions.isEmpty, blocks.contains(where: { if case .referenceDefinition = $0 { true } else { false } }) else { return blocks }
        var result: [MarkdownLaTeXBlock] = []
        var gap = 0
        for block in blocks {
            switch block {
            case .referenceDefinition: continue
            case .spacer(let count): gap = max(count, gap)
            default:
                if !result.isEmpty && gap > 0 { result.append(.spacer(gap)) }
                result.append(block)
                gap = 0
            }
        }
        return result
    }

    /// Locate the definition at the beginning of a paragraph. Foundation validates the
    /// candidate so ordinary text with an unmatched label, destination or title is retained.
    static func prefix(in source: String) -> Range<String.Index>? {
        let spaces = source.prefix { $0 == " " }
        guard spaces.count <= 3, source[spaces.endIndex...].hasPrefix("[") else { return nil }
        var cursor = source.index(after: spaces.endIndex)
        while cursor < source.endIndex, source[cursor] != "]" {
            if source[cursor] == "[" { return nil }
            if source[cursor] == "\\" { source.formIndex(after: &cursor); if cursor == source.endIndex { return nil } }
            source.formIndex(after: &cursor)
        }
        guard source[cursor...].hasPrefix("]:") else { return nil }
        cursor = source.index(cursor, offsetBy: 2)
        var end = source[cursor...].firstIndex(of: "\n") ?? source.endIndex
        if source[cursor..<end].allSatisfy(\.isWhitespace), end < source.endIndex {
            cursor = source.index(after: end)
            end = source[cursor...].firstIndex(of: "\n") ?? source.endIndex
        }
        func consumesDefinition(through end: String.Index) -> Bool {
            (try? AttributedString(markdown: String(source[..<end])).characters.isEmpty) == true
        }
        let destinationLineIsComplete = consumesDefinition(through: end)
        var next = end
        if next < source.endIndex { source.formIndex(after: &next) }
        let following = source[next...].drop(while: { $0 == " " || $0 == "\t" })
        // A title may begin on the destination line or the next line, and may span lines.
        if !destinationLineIsComplete || following.first.map({ "\"'(".contains($0) }) == true {
            var candidate = next
            while candidate < source.endIndex {
                let lineEnd = source[candidate...].firstIndex(of: "\n") ?? source.endIndex
                let line = source[candidate..<lineEnd]
                if line.allSatisfy(\.isWhitespace) { break }
                if let last = line.last(where: { !$0.isWhitespace }), "\"')".contains(last),
                   consumesDefinition(through: lineEnd) {
                    return source.startIndex..<(lineEnd == source.endIndex ? lineEnd : source.index(after: lineEnd))
                }
                if lineEnd == source.endIndex { break }
                candidate = source.index(after: lineEnd)
            }
        }
        return destinationLineIsComplete ? source.startIndex..<next : nil
    }
}
