import Foundation
import CoreFoundation

/// Extracts static HTML without loading resources or running page scripts.
public struct HTMLDocument {
    public let title: String?
    public let content: String
    private let icon: String?
    private let base: String?

    public func favicon(relativeTo page: URL) -> URL? {
        func webURL(_ reference: String, base: URL) -> URL? {
            guard let url = URL(string: reference, relativeTo: base)?.absoluteURL,
                  ["https", "http"].contains(url.scheme?.lowercased()) else { return nil }
            return url
        }
        if let icon, let url = webURL(icon, base: base.flatMap { webURL($0, base: page) } ?? page) { return url }
        return webURL("/favicon.ico", base: page)
    }

    public init(data: Data, encodingName: String? = nil) throws {
        let source: String?
        if data.starts(with: [0xef, 0xbb, 0xbf]) {
            source = String(data: data.dropFirst(3), encoding: .utf8)
        } else if data.starts(with: [0xff, 0xfe]) || data.starts(with: [0xfe, 0xff]) {
            source = String(data: data, encoding: .utf16)
        } else {
            let prefix = String(decoding: data.prefix(1024), as: UTF8.self)
            var scanner = HTMLScanner(prefix)
            var declared: String?
            while let token = scanner.next() {
                if case let .start(name, attrs) = token, name == "meta", let charset = attrs["charset"] {
                    declared = charset
                    break
                }
            }
            var decoded: String?
            for label in [encodingName, declared].compactMap({ $0 }) {
                let encoding = CFStringConvertIANACharSetNameToEncoding(label as CFString)
                if encoding != kCFStringEncodingInvalidId {
                    decoded = String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
                    if decoded != nil { break }
                }
            }
            source = decoded ?? String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252)
        }
        guard let source else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        self.init(source)
    }

    public init(_ html: String) {
        var scanner = HTMLScanner(html)
        var stack: [Frame] = [], chunks: [String] = []
        var size = 0, linked = 0
        var openCounts: [String: Int] = [:]
        var best: (score: Double, length: Int, semantic: Bool, range: Range<Int>)?
        var titles: [String: String] = [:], icons: [String: String] = [:], base: String?
        func normalized(_ range: Range<Int>) -> String {
            chunks[range].joined().split(separator: "\n").map { line in
                line.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        func close() {
            guard let frame = stack.popLast() else { return }
            let name = frame.name
            openCounts[name, default: 1] -= 1
            if ["h1","h2"].contains(name), !frame.hidden {
                let text = normalized(frame.start..<chunks.count)
                if !text.isEmpty, titles[name] == nil { titles[name] = text }
            }
            guard !frame.hidden else { return }
            let length = size - frame.size
            if ["main","article","section","div"].contains(name), length > 0 {
                let density = 1 - Double(linked - frame.linked) / Double(length)
                let weight: Double = name == "main" ? 3 : name == "article" ? 2.5 : name == "section" ? 1.2 : 1
                let score = Double(length) * density * density * weight
                if score > (best?.score ?? 0) { best = (score, length, name == "main" || name == "article", frame.start..<chunks.count) }
            }
            if Self.blocks.contains(name) { chunks.append("\n") }
        }
        while let token = scanner.next() {
            switch token {
            case .text(let value):
                guard stack.last?.hidden != true else { continue }
                let words = value.split(whereSeparator: \.isWhitespace)
                let count = words.reduce(0) { $0 + $1.utf8.count }
                size += count
                if stack.last?.inLink == true { linked += count }
                chunks.append(value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " "))
            case .end(let name):
                if openCounts[name, default: 0] > 0, let match = stack.lastIndex(where: { $0.name == name }) {
                    while stack.count > match { close() }
                }
            case .start(let name, let a):
                if name == "body", let head = stack.lastIndex(where: { $0.name == "head" }) {
                    while stack.count > head { close() }
                }
                let href = a["href"].flatMap { $0.isEmpty ? nil : $0 }
                if name == "base", base == nil { base = href }
                if name == "meta" {
                    switch a["property"]?.lowercased() {
                    case "og:title": if titles["og"] == nil { titles["og"] = a["content"] }
                    case "og:image": if icons["og"] == nil { icons["og"] = a["content"] }
                    default: break
                    }
                }
                if name == "link" {
                    for kind in (a["rel"] ?? "").lowercased().split(whereSeparator: \.isWhitespace) where icons[String(kind)] == nil {
                        icons[String(kind)] = href
                    }
                }
                if ["script","style","textarea","title"].contains(name) {
                    let value = scanner.rawText(name, capture: name == "title")
                    if name == "title", titles["title"] == nil { titles["title"] = value }
                    continue
                }
                if name == "p", stack.last?.name == "p" { close() }
                let hidden = stack.last?.hidden == true || Self.hidden.contains(name) || a["hidden"] != nil ||
                    a["aria-hidden"]?.lowercased() == "true"
                if !hidden, Self.blocks.contains(name) || name == "br" { chunks.append("\n") }
                if !Self.void.contains(name) {
                    openCounts[name, default: 0] += 1
                    stack.append(Frame(name: name, start: chunks.count, size: size, linked: linked,
                                       hidden: hidden, inLink: name == "a" || stack.last?.inLink == true))
                }
            }
        }
        while !stack.isEmpty { close() }
        title = ["title","og","h1","h2"].compactMap { titles[$0]?.trimmingCharacters(in: .whitespacesAndNewlines) }.first {
            !$0.isEmpty && !["首页","欢迎","无标题","default title","welcome","untitled","home"].contains($0.lowercased())
        }
        icon = icons["icon"] ?? icons["apple-touch-icon"] ?? icons["og"]
        self.base = base
        if let best, best.semantic || best.length > size / 2 { content = normalized(best.range) }
        else { content = normalized(0..<chunks.count) }
    }

    private struct Frame {
        let name: String, start: Int, size: Int, linked: Int, hidden: Bool, inLink: Bool
    }
    private static let blocks: Set<String> = ["p","article","main","section","div","h1","h2","h3","h4","h5","h6","li","tr","blockquote","pre","hr","td","th"]
    private static let hidden: Set<String> = ["head","nav","aside","footer","template","noscript","svg","canvas","form"]
    private static let void: Set<String> = ["area","base","br","col","embed","hr","img","input","link","meta","param","source","track","wbr"]
}
