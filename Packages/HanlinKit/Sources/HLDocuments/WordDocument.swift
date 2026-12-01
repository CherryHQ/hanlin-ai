import Foundation

public enum WordDocument {
    public static func text(fromDocumentXML data: Data) throws -> String {
        let reader = WordTextReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        guard parser.parse(), parser.parserError == nil, reader.hasBody else { throw CocoaError(.fileReadCorruptFile) }
        return reader.paragraphs.joined(separator: "\n")
    }

    public static func transcript(title: String, messages: [(speaker: String, text: String)]) throws -> Data {
        var xml = #"<?xml version="1.0" encoding="UTF-8"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body>"#
        func paragraph(_ text: String, bold: Bool = false) {
            xml += "<w:p><w:r>"
            if bold { xml += "<w:rPr><w:b/></w:rPr>" }
            xml += #"<w:t xml:space="preserve">"#
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 9: xml += #"</w:t><w:tab/><w:t xml:space="preserve">"#
                case 10: xml += #"</w:t><w:br/><w:t xml:space="preserve">"#
                case 38: xml += "&amp;"
                case 60: xml += "&lt;"
                case 62: xml += "&gt;"
                case 32...0xd7ff, 0xe000...0xfffd, 0x10000...0x10ffff: xml.unicodeScalars.append(scalar)
                default: break
                }
            }
            xml += "</w:t></w:r></w:p>"
        }
        paragraph(title, bold: true)
        for message in messages {
            paragraph(message.speaker, bold: true)
            paragraph(message.text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"))
        }
        xml += "<w:sectPr/></w:body></w:document>"
        var archive = ZipWriter()
        try archive.add("[Content_Types].xml", content: #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>"#)
        try archive.add("_rels/.rels", content: #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>"#)
        try archive.add("word/document.xml", content: xml)
        return try archive.finish()
    }
}

private final class WordTextReader: NSObject, XMLParserDelegate {
    var hasBody = false
    var paragraphs: [String] = []
    private var paragraph: String?
    private var inText = false
    private var inBody = false
    private func isWord(_ namespace: String?) -> Bool {
        namespace == "http://schemas.openxmlformats.org/wordprocessingml/2006/main" ||
        namespace == "http://purl.oclc.org/ooxml/wordprocessingml/main"
    }
    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        guard isWord(namespaceURI) else { return }
        if element == "body" { inBody = true; hasBody = true }
        guard inBody else { return }
        switch element {
        case "p":
            if let paragraph, !paragraph.isEmpty { paragraphs.append(paragraph) }
            paragraph = ""
        case "t":
            if paragraph == nil { paragraph = "" }
            inText = true
        case "tab": paragraph?.append("\t")
        case "br", "cr": paragraph?.append("\n")
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCharacters text: String) {
        if inText { paragraph?.append(text) }
    }
    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        if inText { paragraph?.append(String(decoding: data, as: UTF8.self)) }
    }
    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard isWord(namespaceURI) else { return }
        switch element {
        case "p":
            if let paragraph { paragraphs.append(paragraph) }
            paragraph = nil
        case "t": inText = false
        case "body": inBody = false
        default: break
        }
    }
}
