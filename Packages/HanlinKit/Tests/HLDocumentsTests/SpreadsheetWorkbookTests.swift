import Foundation
import Testing
import HLDocuments

@Test func worksheetOrderPathsRichStringsAndCachedFormulaValues() throws {
    let parts = [
        "_rels/.rels": "<Relationships><Relationship Id='root' Type='test/officeDocument' Target='docs/book.xml'/></Relationships>",
        "docs/book.xml": "<workbook xmlns:r='urn:rels'><sheets><sheet name='Second' r:id='b'/><sheet name='First' r:id='a'/></sheets></workbook>",
        "docs/_rels/book.xml.rels": """
        <Relationships><Relationship Id='a' Type='test/worksheet' Target='sheets/a.xml'/>
        <Relationship Id='b' Type='test/worksheet' Target='/docs/sheets/b.xml'/>
        <Relationship Id='s' Type='test/sharedStrings' Target='../common/strings.xml'/></Relationships>
        """,
        "common/strings.xml": "<sst><si><r><t>A &amp; </t></r><rPh><t>ignore</t></rPh><r><t>B</t></r></si></sst>",
        "docs/sheets/b.xml": """
        <worksheet><sheetData><row><c r='A1' t='s'><v>0</v></c><c r='C1'><f>1+1</f><v>2</v></c>
        <c t='inlineStr'><is><r><t>one</t></r><r><t> two</t></r></is></c></row></sheetData></worksheet>
        """
    ]
    let workbook = try SpreadsheetWorkbook { try Data(#require(parts[$0]).utf8) }
    #expect(workbook.sheets.map(\.name) == ["Second", "First"])
    var values: [String?] = []
    var refs: [String?] = []
    try workbook.rows(in: workbook.sheets[0]) { row in
        values += row.map(\.value)
        refs += row.map(\.reference)
    }
    #expect(values == ["A & B", "2", "one two"])
    #expect(refs == ["A1", "C1", nil])
}
