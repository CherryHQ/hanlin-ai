import Foundation
import Testing
import HLDocuments

@Test func presentationUsesDeclaredSlideOrderAndDrawingParagraphs() throws {
    func slide(_ text: String) -> String {
        """
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
        <p:cSld><p:spTree><a:p><a:r><a:t>\(text)</a:t></a:r><a:br/><a:r><a:t>line</a:t></a:r></a:p>
        <a:p><a:r><a:t>paragraph</a:t></a:r></a:p></p:spTree></p:cSld><p:extLst>metadata</p:extLst></p:sld>
        """
    }
    var parts = [
        "_rels/.rels": "<Relationships><Relationship Id='doc' Type='r/officeDocument' Target='ppt/presentation.xml'/></Relationships>",
        "ppt/presentation.xml": "<p:presentation xmlns:p='p' xmlns:r='r'><p:sldIdLst><p:sldId id='9' r:id='b'/><p:sldId id='8' r:id='a'/></p:sldIdLst></p:presentation>",
        "ppt/_rels/presentation.xml.rels": "<Relationships><Relationship Id='a' Type='r/slide' Target='slides/slide1.xml'/><Relationship Id='b' Type='r/slide' Target='slides/slide2.xml'/></Relationships>",
        "ppt/slides/slide1.xml": slide("last"), "ppt/slides/slide2.xml": slide("first &amp; next")
    ]
    func read(_ path: String) throws -> Data {
        guard let value = parts[path] else { throw CocoaError(.fileReadNoSuchFile) }
        return Data(value.utf8)
    }
    #expect(try PresentationDocument.text(read: read) == "first & next\nline\nparagraph\n\nlast\nline\nparagraph")
    parts.removeValue(forKey: "ppt/slides/slide2.xml")
    #expect(throws: (any Error).self) { try PresentationDocument.text(read: read) }
}
