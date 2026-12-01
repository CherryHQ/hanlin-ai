import Foundation

public enum KnowledgeSegments {
    /// Keep complete lines and heading context where they fit. Oversized lines split at character boundaries.
    public static func split(_ section: String, limit: Int = 1000, overlap: Int = 200) -> [String] {
        guard limit > 0, !section.isEmpty else { return [] }
        guard section.count > limit else { return [section] }
        let lines = section.components(separatedBy: "\n")
        let headings = lines.prefix { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        let heading = headings.joined(separator: "\n")
        let repeatHeading = !heading.isEmpty && heading.count + 1 < limit && headings.count < lines.count
        let prefix = repeatHeading ? heading + "\n" : ""
        let capacity = limit - prefix.count
        var result: [String] = []
        var buffer: [String] = []
        var length = 0

        func appendLine(_ line: String) {
            let size = line.count
            if !buffer.isEmpty && length + 1 + size > capacity {
                result.append(prefix + buffer.joined(separator: "\n"))
                let budget = min(overlap, capacity - size - 1)
                var kept = 0, count = 0
                for previous in buffer.reversed() {
                    let next = kept + previous.count + (count == 0 ? 0 : 1)
                    guard next <= budget else { break }
                    kept = next
                    count += 1
                }
                buffer = Array(buffer.suffix(count))
                length = kept
            }
            length += (buffer.isEmpty ? 0 : 1) + size
            buffer.append(line)
        }
        for line in lines.dropFirst(repeatHeading ? headings.count : 0) {
            var remaining = line[...]
            while let boundary = remaining.index(remaining.startIndex, offsetBy: capacity, limitedBy: remaining.endIndex),
                  boundary != remaining.endIndex {
                appendLine(String(remaining[..<boundary]))
                remaining = remaining[boundary...]
            }
            appendLine(String(remaining))
        }
        if !buffer.isEmpty { result.append(prefix + buffer.joined(separator: "\n")) }
        return result
    }
}
