import Foundation

public struct MarkdownImage: Equatable, Sendable {
    public let url: URL
    public let alt: String
}

struct ParagraphImages {
    let source: String
    let images: [MarkdownImage]
    let prefix: String

    init?(_ input: String, references: MarkdownReferences) {
        guard input.contains("![") else { source = input; images = []; prefix = ""; return }
        // Replacing the whole image with a token keeps an enclosing link's URL independent
        // of the image URL, and keeps adjacent occurrences of the same image distinct.
        var token = "HLIMAGEPLACEHOLDER"
        while input.contains(token) { token += "X" }
        prefix = token
        let code = CodeSpanIndex(input)
        var rewritten = ""
        var found: [MarkdownImage] = []
        var cursor = input.startIndex
        while cursor < input.endIndex {
            if let end = code.end(in: input, at: cursor) {
                rewritten += input[cursor..<end]
                cursor = end
                continue
            }
            guard input[cursor...].hasPrefix("!["), !isEscaped(input, at: cursor) else {
                rewritten.append(input[cursor]); input.formIndex(after: &cursor); continue
            }
            let label = input.index(after: cursor)
            guard let afterLabel = Self.end(in: input, from: label, open: "[", close: "]") else {
                rewritten.append("!"); input.formIndex(after: &cursor); continue
            }
            let end: String.Index
            if input[afterLabel...].first == "(" {
                guard let close = Self.end(in: input, from: afterLabel, open: "(", close: ")") else { return nil }
                end = close
            } else if input[afterLabel...].first == "[" {
                guard let close = Self.end(in: input, from: afterLabel, open: "[", close: "]") else { return nil }
                end = close
            } else {
                end = afterLabel
            }
            let imageSource = references.includingDefinitions(String(input[cursor..<end]))
            guard let parsed = try? AttributedString(markdown: imageSource),
                  let url = parsed.runs.first?.imageURL, parsed.runs.allSatisfy({ $0.imageURL == url }) else {
                rewritten.append("!"); input.formIndex(after: &cursor); continue
            }
            let alt = String(parsed.characters)
            rewritten += token + String(found.count) + "Z"
            found.append(MarkdownImage(url: url, alt: alt == "\u{fffc}" ? "" : alt))
            cursor = end
        }
        source = rewritten
        images = found
    }

    private static func end(in input: String, from start: String.Index, open: Character, close: Character) -> String.Index? {
        var depth = 1
        var cursor = input.index(after: start)
        while cursor < input.endIndex {
            let char = input[cursor]
            input.formIndex(after: &cursor)
            if char == "\\" {
                if cursor < input.endIndex { input.formIndex(after: &cursor) }
            } else if char == open { depth += 1 }
            else if char == close {
                depth -= 1
                if depth == 0 { return cursor }
            }
        }
        return nil
    }
}
