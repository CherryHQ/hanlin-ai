import Foundation

struct HTMLScanner {
    enum Token { case text(String), start(String, [String: String]), end(String) }
    private let bytes: [UInt8]
    private var i = 0
    init(_ html: String) { bytes = Array(html.utf8) }

    private func space(_ b: UInt8) -> Bool { [9,10,12,13,32].contains(b) }
    private func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
    private func string(_ start: Int, _ end: Int) -> String { String(decoding: bytes[start..<end], as: UTF8.self) }
    private mutating func spaces() { while i < bytes.count, space(bytes[i]) { i += 1 } }

    mutating func rawText(_ name: String, capture: Bool) -> String {
        let start = i
        let close = Array(("</" + name).utf8)
        while i < bytes.count {
            if bytes[i] == 60, i + close.count < bytes.count,
               bytes[i..<i + close.count].map({ (65...90).contains($0) ? $0 + 32 : $0 }).elementsEqual(close) {
                let next = bytes[i + close.count]
                if space(next) || next == 62 || next == 47 {
                    let value = capture ? Self.decode(string(start, i)) : ""
                    while i < bytes.count, bytes[i] != 62 { i += 1 }
                    i = min(i + 1, bytes.count)
                    return value
                }
            }
            i += 1
        }
        return capture ? Self.decode(string(start, i)) : ""
    }

    mutating func next() -> Token? {
        while i < bytes.count {
            let start = i
            if bytes[i] != 60 {
                while i < bytes.count, bytes[i] != 60 { i += 1 }
                return .text(Self.decode(string(start, i)))
            }
            i += 1
            guard i < bytes.count else { return .text("<") }
            if bytes[i...].starts(with: [33,45,45]) {
                i += 3
                while i + 2 < bytes.count, !bytes[i...].starts(with: [45,45,62]) { i += 1 }
                i = min(bytes.count, i + 3)
                continue
            }
            if bytes[i] == 33 || bytes[i] == 63 {
                while i < bytes.count, bytes[i] != 62 { i += 1 }
                i = min(i + 1, bytes.count)
                continue
            }
            let closing = bytes[i] == 47
            let nameStart = i + (closing ? 1 : 0)
            guard nameStart < bytes.count, letter(bytes[nameStart]) else { return .text("<") }
            i = nameStart
            while i < bytes.count, !space(bytes[i]), bytes[i] != 47, bytes[i] != 62 { i += 1 }
            let name = string(nameStart, i).lowercased()
            var attributes: [String: String] = [:]
            while i < bytes.count {
                spaces()
                guard i < bytes.count else { break }
                if bytes[i] == 62 { i += 1; break }
                if bytes[i] == 47 { i += 1; continue }
                let keyStart = i
                while i < bytes.count, !space(bytes[i]), ![47,61,62].contains(bytes[i]) { i += 1 }
                let key = string(keyStart, i).lowercased()
                spaces()
                var value = ""
                if i < bytes.count, bytes[i] == 61 {
                    i += 1
                    spaces()
                    if i < bytes.count, bytes[i] == 34 || bytes[i] == 39 {
                        let quote = bytes[i]
                        i += 1
                        let from = i
                        while i < bytes.count, bytes[i] != quote { i += 1 }
                        value = string(from, i)
                        i = min(bytes.count, i + 1)
                    } else {
                        let from = i
                        while i < bytes.count, !space(bytes[i]), bytes[i] != 62 { i += 1 }
                        value = string(from, i)
                    }
                }
                if !key.isEmpty, attributes[key] == nil { attributes[key] = Self.decode(value, attribute: true) }
            }
            return closing ? .end(name) : .start(name, attributes)
        }
        return nil
    }

    private static let entities: [String: String] = {
        guard let url = Bundle.module.url(forResource: "entities", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    private static func decode(_ source: String, attribute: Bool = false) -> String {
        guard source.contains("&") else { return source }
        let bytes = Array(source.utf8)
        var out: [UInt8] = [], i = 0
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            guard byte == 38 else { out.append(byte); continue }
            let start = i
            if i < bytes.count, bytes[i] == 35 {
                var pos = i + 1
                let hex = pos < bytes.count && (bytes[pos] == 120 || bytes[pos] == 88)
                if hex { pos += 1 }
                let digits = pos
                var code = 0
                while pos < bytes.count {
                    let b = bytes[pos]
                    let value: Int
                    switch b {
                    case 48...57: value = Int(b) - 48
                    case 65...70 where hex: value = Int(b) - 55
                    case 97...102 where hex: value = Int(b) - 87
                    default: value = -1
                    }
                    guard value >= 0 else { break }
                    code = min(0x110000, code * (hex ? 16 : 10) + value)
                    pos += 1
                }
                if pos > digits {
                    let scalar = code == 0 ? nil : UnicodeScalar(code)
                    out.append(contentsOf: String(scalar ?? "\u{fffd}").utf8)
                    i = pos + (pos < bytes.count && bytes[pos] == 59 ? 1 : 0)
                    continue
                }
            } else {
                var end = start
                while end < bytes.count, end - start < 32, asciiAlphanumeric(bytes[end]) { end += 1 }
                if end < bytes.count, bytes[end] == 59 { end += 1 }
                while end > start {
                    if let decoded = entities[String(decoding: bytes[start..<end], as: UTF8.self)] {
                        if !attribute || bytes[end - 1] == 59 || end == bytes.count ||
                            (!asciiAlphanumeric(bytes[end]) && bytes[end] != 61) {
                            out.append(contentsOf: decoded.utf8)
                            i = end
                        }
                        break
                    }
                    end -= 1
                }
                if i != start { continue }
            }
            out.append(byte)
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func asciiAlphanumeric(_ b: UInt8) -> Bool {
        (48...57).contains(b) || (65...90).contains(b) || (97...122).contains(b)
    }
}
