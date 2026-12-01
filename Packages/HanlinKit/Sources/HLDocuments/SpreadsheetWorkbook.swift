import Foundation

/// Reads SpreadsheetML package parts in workbook tab order.
public struct SpreadsheetWorkbook {
    public struct Cell {
        public let reference: String?
        public let value: String?
    }
    public struct Sheet {
        public let name: String
        public let path: String
    }
    public let sheets: [Sheet]
    private let strings: [String]
    private let read: (String) throws -> Data

    public init(read: @escaping (String) throws -> Data) throws {
        self.read = read
        let package = try OfficePackage(read: read)
        let rels = package.links
        let folder = package.folder
        let path = package.mainPart
        var sheets: [Sheet] = []
        var used = Set<String>()
        try Parts.parse(read(path), root: "workbook") { path, attributes in
            guard path == ["workbook", "sheets", "sheet"] else { return }
            guard let id = attributes["r:id"] ?? attributes.first(where: { $0.key.hasSuffix(":id") })?.value,
                  used.insert(id).inserted, let link = rels[id] else { throw CocoaError(.fileReadCorruptFile) }
            if link.type == "worksheet" {
                let part = try OfficePackage.resolve(link.target, relativeTo: folder)
                sheets.append(Sheet(name: attributes["name"] ?? part, path: part))
            }
        }
        self.sheets = sheets
        var strings: [String] = []
        if let link = rels.values.first(where: { $0.type == "sharedStrings" }) {
            var value = ""
            try Parts.parse(read(try OfficePackage.resolve(link.target, relativeTo: folder)), root: "sst") { path, _ in
                if path == ["sst", "si"] { value = "" }
            } text: { path, fragment in
                if path == ["sst", "si", "t"] || path == ["sst", "si", "r", "t"] { value += fragment }
            } end: { path in
                if path == ["sst", "si"] { strings.append(value) }
            }
        }
        self.strings = strings
    }

    public func rows(in sheet: Sheet, visit: @escaping ([Cell]) throws -> Void) throws {
        var cells: [Cell] = []
        var type: String?
        var reference: String?
        var value: String?
        try Parts.parse(read(sheet.path), root: "worksheet") { path, attributes in
            if path == ["worksheet", "sheetData", "row"] {
                try Task.checkCancellation()
                cells.removeAll(keepingCapacity: true)
            } else if path == ["worksheet", "sheetData", "row", "c"] {
                type = attributes["t"]
                reference = attributes["r"]
                value = nil
            }
        } text: { path, fragment in
            guard path.starts(with: ["worksheet", "sheetData", "row", "c"]) else { return }
            let tail = path.dropFirst(4)
            if tail == ["v"] || tail == ["is", "t"] || tail == ["is", "r", "t"] {
                if value == nil { value = "" }
                value?.append(fragment)
            }
        } end: { path in
            if path == ["worksheet", "sheetData", "row", "c"] {
                if type == "s" {
                    guard let index = value.flatMap(Int.init), strings.indices.contains(index) else {
                        throw NSError(domain: "SpreadsheetML", code: 1, userInfo: [NSLocalizedDescriptionKey: "XLSX 单元格引用的共享字符串不存在"])
                    }
                    value = strings[index]
                }
                cells.append(Cell(reference: reference, value: value))
            } else if path == ["worksheet", "sheetData", "row"] {
                try visit(cells)
            }
        }
    }
}
