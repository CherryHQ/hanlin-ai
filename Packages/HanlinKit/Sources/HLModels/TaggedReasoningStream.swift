import Foundation

/// GLM-Z1 can prefix its answer with a reasoning block in the content channel.
public struct TaggedReasoningStream {
    private enum Phase { case opening, reasoning, content }
    private var phase: Phase
    private var pending = ""

    public init(enabled: Bool) { phase = enabled ? .opening : .content }

    public mutating func consume(_ delta: String, finished: Bool) -> (reasoning: String, content: String) {
        guard phase != .content else { return ("", delta) }
        var text = pending + delta
        pending = ""
        if phase == .opening {
            let candidate = text.drop(while: { $0.isWhitespace })
            if candidate.hasPrefix("<think>") {
                phase = .reasoning
                text = String(candidate.dropFirst(7))
            } else if !finished && "<think>".hasPrefix(candidate) {
                pending = text
                return ("", "")
            } else {
                phase = .content
                return ("", text)
            }
        }
        let close = "</think>"
        if let boundary = text.range(of: close) {
            phase = .content
            return (String(text[..<boundary.lowerBound]), String(text[boundary.upperBound...]))
        }
        if !finished, let start = text.suffix(close.count - 1).lastIndex(of: "<"), close.hasPrefix(text[start...]) {
            pending = String(text[start...])
            text.removeSubrange(start...)
        }
        return (text, "")
    }
}
