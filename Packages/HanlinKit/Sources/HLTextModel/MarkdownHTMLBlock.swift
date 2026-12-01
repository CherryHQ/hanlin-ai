import Foundation

enum MarkdownHTMLBlock {
    private static let blockTags = Set("""
    address article aside base basefont blockquote body caption center col colgroup dd details dialog dir div dl dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hgroup hr html iframe legend li link main menu menuitem nav noframes ol optgroup option p param pre script search section style summary table tbody td textarea tfoot th thead title tr track ul
    """.split(separator: " ").map(String.init))

    private static let completeTag = try! NSRegularExpression(pattern:
        #"^(?:</[A-Za-z][A-Za-z0-9-]*[ \t]*>|<[A-Za-z][A-Za-z0-9-]*(?:[ \t]+[A-Za-z_:][A-Za-z0-9_.:-]*(?:[ \t]*=[ \t]*(?:[^ \t"'=<>`]+|'[^']*'|"[^"]*"))?)*[ \t]*/?>)[ \t]*$"#)

    enum End: Equatable {
        case blank, rawTag, marker(String)

        func matches(_ line: String) -> Bool {
            switch self {
            case .blank: return line.allSatisfy { $0 == " " || $0 == "\t" }
            case .marker(let marker): return line.contains(marker)
            case .rawTag: return line.range(of: #"</(?:pre|style|script|textarea)>"#, options: [.regularExpression, .caseInsensitive]) != nil
            }
        }
    }

    static func starts(_ line: String, paragraphOpen: Bool) -> Bool {
        end(for: line, paragraphOpen: paragraphOpen) != nil
    }

    static func end(for line: String, paragraphOpen: Bool) -> End? {
        let spaces = line.prefix { $0 == " " }
        guard spaces.count <= 3 else { return nil }
        let body = line[spaces.endIndex...]
        guard body.first == "<" else { return nil }
        if body.hasPrefix("<!--") { return .marker("-->") }
        if body.hasPrefix("<?") { return .marker("?>") }
        if body.hasPrefix("<![CDATA[") { return .marker("]]>") }
        if body.hasPrefix("<!"), let first = body.dropFirst(2).first, first.isASCII && first.isUppercase { return .marker(">") }
        let closing = body.hasPrefix("</")
        let rest = body.dropFirst(closing ? 2 : 1)
        let name = rest.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        let tail = rest[name.endIndex...]
        let boundary = tail.isEmpty || tail.first?.isWhitespace == true || tail.first == ">"
        let tag = name.lowercased()
        if !closing, boundary, ["pre", "style", "script", "textarea"].contains(tag) { return .rawTag }
        if blockTags.contains(tag), boundary || tail.hasPrefix("/>") { return .blank }
        guard !paragraphOpen else { return nil }
        let source = String(body)
        return completeTag.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)) != nil ? .blank : nil
    }
}
