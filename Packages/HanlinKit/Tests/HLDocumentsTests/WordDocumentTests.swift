import Foundation
import Testing
import HLDocuments

@Test func wordTextPreservesParagraphsWhitespaceAndBreaks() throws {
    let xml = """
    <doc:document xmlns:doc="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><doc:body>
    <doc:p><doc:r><doc:t xml:space="preserve"> A &amp; B </doc:t><doc:tab/><doc:t>C</doc:t><doc:br/><doc:t>D</doc:t></doc:r></doc:p>
    <doc:p/><doc:p><doc:r><doc:instrText>ignored</doc:instrText><doc:t>结尾</doc:t></doc:r></doc:p></doc:body></doc:document>
    """
    #expect(try WordDocument.text(fromDocumentXML: Data(xml.utf8)) == " A & B \tC\nD\n\n结尾")
}
