import Foundation

struct OfficePackage {
    typealias Link = (type: String, target: String)
    let mainPart: String
    let folder: String
    let links: [String: Link]

    init(read: (String) throws -> Data) throws {
        let root = try Self.relationships(read("_rels/.rels"))
        let documents = root.values.filter { $0.type == "officeDocument" }
        guard documents.count == 1, let document = documents.first else { throw CocoaError(.fileReadCorruptFile) }
        mainPart = try Self.resolve(document.target, relativeTo: "")
        folder = (mainPart as NSString).deletingLastPathComponent
        let name = (mainPart as NSString).lastPathComponent
        let rels = try Self.resolve("_rels/" + name + ".rels", relativeTo: folder)
        links = try Self.relationships(read(rels))
    }

    private static func relationships(_ data: Data) throws -> [String: (type: String, target: String)] {
        var links: [String: (type: String, target: String)] = [:]
        try Parts.parse(data, root: "Relationships") { path, a in
            guard path == ["Relationships", "Relationship"], a["TargetMode"] != "External" else { return }
            guard let id = a["Id"], let target = a["Target"], let type = a["Type"]?.split(separator: "/").last,
                  links[id] == nil else { throw CocoaError(.fileReadCorruptFile) }
            links[id] = (String(type), target)
        }
        return links
    }

    static func resolve(_ target: String, relativeTo folder: String) throws -> String {
        var parts = target.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in target.split(separator: "/") {
            if part == ".." {
                guard parts.popLast() != nil else { throw CocoaError(.fileReadCorruptFile) }
            } else if part != "." { parts.append(String(part)) }
        }
        guard !parts.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return parts.joined(separator: "/")
    }
}

final class Parts: NSObject, XMLParserDelegate {
    var path: [String] = []
    var failure: Error?
    var start: ([String], [String: String]) throws -> Void = { _, _ in }
    var text: ([String], String) -> Void = { _, _ in }
    var end: ([String]) throws -> Void = { _ in }

    static func parse(_ data: Data, root: String, start: @escaping ([String], [String: String]) throws -> Void,
                      text: @escaping ([String], String) -> Void = { _, _ in }, end: @escaping ([String]) throws -> Void = { _ in }) throws {
        let reader = Parts()
        reader.start = { path, attributes in
            guard path.first == root else { throw CocoaError(.fileReadCorruptFile) }
            try start(path, attributes)
        }
        reader.text = text
        reader.end = end
        let parser = XMLParser(data: data)
        parser.delegate = reader
        let success = parser.parse()
        if let failure = reader.failure { throw failure }
        guard success, parser.parserError == nil else { throw CocoaError(.fileReadCorruptFile) }
    }
    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        path.append(String(element.split(separator: ":").last ?? ""))
        do { try start(path, attributes) } catch { failure = error; parser.abortParsing() }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) { text(path, string) }
    func parser(_ parser: XMLParser, foundCDATA data: Data) { text(path, String(decoding: data, as: UTF8.self)) }
    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        do { try end(path) } catch { failure = error; parser.abortParsing() }
        path.removeLast()
    }
}
