import Foundation

public enum SpreadsheetValue: Sendable {
    case text(String), integer(Int64), real(Double), blob(Data), empty
}

public enum SpreadsheetExport {
    public static func workbook(_ sheets: [[[SpreadsheetValue]]]) throws -> Data {
        guard !sheets.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let package = "http://schemas.openxmlformats.org/package/2006/relationships"
        var book = "<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\"><sheets>"
        var links = "<Relationships xmlns=\"\(package)\">"
        var types = #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>"#
        var archive = ZipWriter()
        for (index, rows) in sheets.enumerated() {
            let n = index + 1
            let path = "worksheets/sheet\(n).xml"
            book += "<sheet name=\"Result \(n)\" sheetId=\"\(n)\" r:id=\"r\(n)\"/>"
            links += "<Relationship Id=\"r\(n)\" Type=\"\(rel)/worksheet\" Target=\"\(path)\"/>"
            types += "<Override PartName=\"/xl/\(path)\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
            var xml = "<worksheet xmlns=\"\(main)\"><sheetData>"
            for (row, cells) in rows.enumerated() {
                guard row < 1_048_576, cells.count <= 16_384 else { throw CocoaError(.fileWriteOutOfSpace) }
                xml += "<row r=\"\(row + 1)\">"
                for (column, value) in cells.enumerated() {
                    var number = column + 1, letters = ""
                    while number > 0 {
                        number -= 1
                        letters = String(UnicodeScalar(65 + number % 26)!) + letters
                        number /= 26
                    }
                    let start = "<c r=\"\(letters)\(row + 1)\""
                    let text: String
                    switch value {
                    case .empty: xml += start + "/>"; continue
                    case .integer(let i) where i.magnitude < 1_000_000_000_000_000:
                        xml += start + "><v>\(i)</v></c>"; continue
                    case .real(let d) where d.isFinite:
                        xml += start + "><v>\(d)</v></c>"; continue
                    case .integer(let i): text = String(i)
                    case .real(let d): text = String(d)
                    case .blob(let bytes):
                        guard bytes.count <= 16_382 else { throw CocoaError(.fileWriteOutOfSpace) }
                        text = "0x" + bytes.map { String(format: "%02X", $0) }.joined()
                    case .text(let s): text = s
                    }
                    guard text.utf16.count <= 32_767 else { throw CocoaError(.fileWriteOutOfSpace) }
                    xml += start + #" t="inlineStr"><is><t xml:space="preserve">"#
                    for scalar in text.unicodeScalars {
                        switch scalar.value {
                        case 38: xml += "&amp;"
                        case 60: xml += "&lt;"
                        case 62: xml += "&gt;"
                        case 13: xml += "&#13;"
                        case 9, 10, 32...0xd7ff, 0xe000...0xfffd, 0x10000...0x10ffff: xml.unicodeScalars.append(scalar)
                        default: throw CocoaError(.fileWriteInapplicableStringEncoding)
                        }
                    }
                    xml += "</t></is></c>"
                }
                xml += "</row>"
            }
            try archive.add("xl/" + path, content: xml + "</sheetData></worksheet>")
        }
        try archive.add("[Content_Types].xml", content: types + "</Types>")
        try archive.add("_rels/.rels", content: "<Relationships xmlns=\"\(package)\"><Relationship Id=\"r1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>")
        try archive.add("xl/workbook.xml", content: book + "</sheets></workbook>")
        try archive.add("xl/_rels/workbook.xml.rels", content: links + "</Relationships>")
        return try archive.finish()
    }
}
