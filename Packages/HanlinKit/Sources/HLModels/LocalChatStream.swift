import Foundation

/// Separates local reasoning and ChatML boundaries without retaining the whole generation.
public struct LocalChatStream {
    public struct Part {
        public var reasoning = ""
        public var content = ""
    }

    public private(set) var stopped = false
    private var thinking: Bool
    private var pending = ""
    public init(thinking: Bool) { self.thinking = thinking }

    public mutating func append(_ delta: String) -> Part {
        var output = Part()
        guard !stopped else { return output }
        var text = pending + delta
        pending = ""
        while !text.isEmpty {
            var markers = ["<|im_end|>", "<|im_start|>"]
            if thinking { markers.append("</think>") }
            if let range = markers.compactMap({ text.range(of: $0) }).min(by: { $0.lowerBound < $1.lowerBound }) {
                if thinking { output.reasoning += text[..<range.lowerBound] }
                else { output.content += text[..<range.lowerBound] }
                if text[range] != "</think>" { stopped = true; break }
                thinking = false
                text = String(text[range.upperBound...])
            } else {
                // Only a trailing partial marker can span the next token boundary.
                if let start = text.suffix(12).lastIndex(of: "<"), markers.contains(where: { $0.hasPrefix(text[start...]) }) {
                    pending = String(text[start...])
                    text.removeSubrange(start...)
                }
                if thinking { output.reasoning += text } else { output.content += text }
                break
            }
        }
        return output
    }

    public mutating func finish() -> Part {
        defer { pending = "" }
        return thinking ? Part(reasoning: pending) : Part(content: pending)
    }
}
