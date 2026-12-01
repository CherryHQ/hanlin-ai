import Foundation

public enum PresentationDocument {
    public static func text(read: (String) throws -> Data) throws -> String {
        let package = try OfficePackage(read: read)
        var slides: [String] = []
        try Parts.parse(read(package.mainPart), root: "presentation") { path, attributes in
            guard path == ["presentation", "sldIdLst", "sldId"] else { return }
            // The unqualified id is numeric; the relationship id belongs to a namespace.
            guard let id = attributes.first(where: { $0.key.hasSuffix(":id") })?.value,
                  let link = package.links[id], link.type == "slide" else { throw CocoaError(.fileReadCorruptFile) }
            slides.append(try OfficePackage.resolve(link.target, relativeTo: package.folder))
        }
        guard !slides.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        var pages: [String] = []
        for path in slides {
            try Task.checkCancellation()
            let reader = SlideText()
            let parser = XMLParser(data: try read(path))
            parser.shouldProcessNamespaces = true
            parser.delegate = reader
            guard parser.parse(), parser.parserError == nil, reader.slide else { throw CocoaError(.fileReadCorruptFile) }
            pages.append(reader.paragraphs.joined(separator: "\n"))
        }
        return pages.joined(separator: "\n\n")
    }
}

private final class SlideText: NSObject, XMLParserDelegate {
    var paragraphs: [String] = []
    var slide = false
    private var inShapes = false
    private var paragraph: String?
    private var inText = false

    private func matches(_ uri: String?, _ vocabulary: String) -> Bool {
        uri == "http://schemas.openxmlformats.org/\(vocabulary)/2006/main" ||
        uri == "http://purl.oclc.org/ooxml/\(vocabulary)/main"
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        if matches(namespaceURI, "presentationml") {
            if element == "sld" { slide = true }
            if element == "spTree" { inShapes = true }
        }
        guard inShapes, matches(namespaceURI, "drawingml") else { return }
        switch element {
        case "p": paragraph = ""
        case "t": inText = true
        case "br": paragraph?.append("\n")
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters text: String) { if inText { paragraph?.append(text) } }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if inText { paragraph?.append(String(decoding: data, as: UTF8.self)) }
    }
    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if matches(namespaceURI, "presentationml"), element == "spTree" { inShapes = false }
        guard inShapes, matches(namespaceURI, "drawingml") else { return }
        if element == "t" { inText = false }
        if element == "p", let value = paragraph { paragraphs.append(value); paragraph = nil }
    }
}
