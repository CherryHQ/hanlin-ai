import Foundation

/// A single paragraph whose inline attributes can be reproduced by the native text renderer.
public struct MarkdownParagraph: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public let text: String
        public let intent: InlinePresentationIntent
        public let link: URL?
        public let image: MarkdownImage?
    }

    public let runs: [Run]

    public init?(_ source: String, references: MarkdownReferences = .init()) {
        guard let extracted = ParagraphImages(source, references: references), let parsed = try? AttributedString(markdown: references.includingDefinitions(extracted.source)), !parsed.characters.isEmpty else { return nil }
        if parsed.runs.count == 1, parsed.runs.first?.inlinePresentationIntent?.contains(.blockHTML) == true {
            runs = [Run(text: source, intent: [], link: nil, image: nil)]
            return
        }
        var runs: [Run] = []
        var skipWhitespace = false
        var paragraphID: Int?
        for run in parsed.runs {
            guard let components = run.presentationIntent?.components, components.count == 1,
                  let component = components.first, case .paragraph = component.kind,
                  paragraphID == nil || paragraphID == component.identity, run.imageURL == nil else { return nil }
            paragraphID = component.identity
            let intent = run.inlinePresentationIntent ?? []
            guard !intent.contains(.blockHTML) else { return nil }
            let text = String(parsed[run.range].characters)
            if intent.contains(.inlineHTML) {
                if !extracted.images.isEmpty && text.contains(extracted.prefix) { return nil }
                let tokens = Self.htmlTokens.matches(in: text, range: NSRange(text.startIndex..., in: text))
                let raw = text as NSString
                for token in tokens {
                    let tag = raw.substring(with: token.range)
                    let isBreak = tag.range(of: #"^</?br(?:[\s/>])"#, options: [.regularExpression, .caseInsensitive]) != nil
                    runs.append(Run(text: isBreak ? "\n" : tag, intent: [], link: run.link, image: nil))
                    skipWhitespace = isBreak
                }
                continue
            }
            var remainder = text[...]
            if skipWhitespace { remainder = remainder.drop(while: \.isWhitespace); skipWhitespace = false }
            while !extracted.images.isEmpty, let token = remainder.range(of: extracted.prefix) {
                let digits = remainder[token.upperBound...].prefix(while: \.isNumber)
                guard !intent.contains(.code), let index = Int(digits), extracted.images.indices.contains(index),
                      remainder[digits.endIndex...].first == "Z" else { return nil }
                if token.lowerBound != remainder.startIndex {
                    runs.append(Run(text: String(remainder[..<token.lowerBound]), intent: intent, link: run.link, image: nil))
                }
                let image = extracted.images[index]
                runs.append(Run(text: image.alt, intent: intent, link: run.link, image: image))
                remainder = remainder[remainder.index(after: digits.endIndex)...]
            }
            if !remainder.isEmpty { runs.append(Run(text: String(remainder), intent: intent, link: run.link, image: nil)) }
        }
        self.runs = runs
    }

    // Foundation may coalesce adjacent HTML tokens. Consume entire quoted attributes and
    // comments before recognizing a break so embedded tag-shaped text remains literal.
    private static let htmlTokens = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?(?:-->|\z)|<!\[CDATA\[[\s\S]*?(?:\]\]>|\z)|<\?[\s\S]*?(?:\?>|\z)|<(?:[^'">]|"[^"]*"|'[^']*')*>|[^<]+|<"#)

}
