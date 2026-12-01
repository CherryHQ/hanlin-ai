import Foundation
import HLDocuments
import HLRuntime

struct SQLTableImport: Sendable {
    let title: String
    let table: SQLTable

    static func load(_ url: URL, persist: Bool) async throws -> (tables: [Self], input: RunWorkspace.Input?) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let format = RunWorkspace.Input.Format(rawValue: url.pathExtension.lowercased()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 8 * 1024 * 1024 + 1) ?? Data()
        guard data.count <= 8 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        let tables = try parse(data, name: url.lastPathComponent, format: format)
        let receipt = persist ? try await RunWorkspace.local.saveInput(data, name: url.lastPathComponent, format: format) : nil
        return (tables, receipt)
    }

    static func restore(_ input: RunWorkspace.Input) async throws -> [Self] {
        let data = try await RunWorkspace.local.loadInput(input)
        return try parse(data, name: input.name, format: input.format)
    }

    private static func parse(_ data: Data, name: String, format: RunWorkspace.Input.Format) throws -> [Self] {
        if format == .csv { return [Self(title: name, table: try SQLTable(csv: data))] }
        let archive = try ZipReader(data: data)
        var expanded: UInt64 = 0
        for entry in archive.entries {
            expanded += UInt64(entry.uncompressedSize)
            guard expanded <= 32 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        }
        let workbook = try archive.spreadsheetWorkbook()
        var imported: [Self] = []
        var cellCount = 0
        for sheet in workbook.sheets {
            var records: [[String]] = []
            var rowCount = 0
            try workbook.rows(in: sheet) { cells in
                rowCount += 1
                guard rowCount <= 100_001 else { throw CocoaError(.fileReadTooLarge) }
                guard !cells.isEmpty else { return }
                var values: [String] = []
                for cell in cells {
                    var column = values.count + 1
                    if let reference = cell.reference {
                        let letters = reference.utf8.prefix { (65...90).contains($0) }
                        let digits = reference.utf8.dropFirst(letters.count)
                        guard !letters.isEmpty, !digits.isEmpty, digits.allSatisfy({ (48...57).contains($0) }) else {
                            throw CocoaError(.fileReadCorruptFile)
                        }
                        column = 0
                        for letter in letters {
                            column = column * 26 + Int(letter) - 64
                            guard column <= 256 else { throw CocoaError(.fileReadTooLarge) }
                        }
                    }
                    guard column <= 256 else { throw CocoaError(.fileReadTooLarge) }
                    if values.count < column { values.append(contentsOf: repeatElement("", count: column - values.count)) }
                    values[column - 1] = cell.value ?? ""
                }
                cellCount += values.count
                guard cellCount <= 1_000_000 else { throw CocoaError(.fileReadTooLarge) }
                records.append(values)
            }
            if !records.isEmpty { imported.append(Self(title: sheet.name, table: try SQLTable(records: records))) }
        }
        guard !imported.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return imported
    }
}
