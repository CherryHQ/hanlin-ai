import Foundation

public struct MarkdownHeading: Equatable, Sendable {
    public let level: Int
    public let source: String

    static func atx(_ line: String) -> Self? {
        guard let body = unindented(line), body.first == "#" else { return nil }
        let hashes = body.prefix { $0 == "#" }
        guard hashes.count <= 6 else { return nil }
        let remainder = body[hashes.endIndex...]
        guard remainder.first.map(isSpace) ?? true else { return nil }
        var end = remainder.endIndex
        while end > remainder.startIndex, isSpace(remainder[remainder.index(before: end)]) {
            remainder.formIndex(before: &end)
        }
        var closing = end
        while closing > remainder.startIndex, remainder[remainder.index(before: closing)] == "#" {
            remainder.formIndex(before: &closing)
        }
        if closing < end, closing > remainder.startIndex, isSpace(remainder[remainder.index(before: closing)]) {
            end = closing
        }
        return Self(level: hashes.count, source: remainder[..<end].trimmingCharacters(in: .whitespaces))
    }

    static func underline(_ line: String) -> Int? {
        guard let body = unindented(line), let marker = body.first, marker == "=" || marker == "-" else { return nil }
        let run = body.prefix { $0 == marker }
        guard body[run.endIndex...].allSatisfy(isSpace) else { return nil }
        return marker == "=" ? 1 : 2
    }

    static func isThematicBreak(_ line: String) -> Bool {
        guard let body = unindented(line), let marker = body.first, "*-_".contains(marker) else { return false }
        var count = 0
        for character in body {
            if character == marker { count += 1 }
            else if !isSpace(character) { return false }
        }
        return count >= 3
    }

    static func setext(_ lines: ArraySlice<String>, level: Int) -> Self? {
        guard let first = lines.first, !first.hasPrefix("    "), !first.hasPrefix("\t"),
              !first.trimmingCharacters(in: .whitespaces).hasPrefix("[") else { return nil }
        let source = lines.map { $0.drop(while: isSpace) }.joined(separator: "\n")
        return Self(level: level, source: source.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func unindented(_ line: String) -> Substring? {
        let spaces = line.prefix { $0 == " " }
        return spaces.count <= 3 ? line[spaces.endIndex...] : nil
    }

    private static func isSpace(_ char: Character) -> Bool { char == " " || char == "\t" }
}
