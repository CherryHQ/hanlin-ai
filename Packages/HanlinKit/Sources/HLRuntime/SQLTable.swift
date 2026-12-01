import Foundation

/// The first row supplies column names. Original cell text is preserved, including leading zeroes.
public struct SQLTable: Sendable {
    public let columns: [String]
    public let rows: [[String]]

    public init(records: [[String]]) throws {
        guard let first = records.first, !first.isEmpty else { throw SQLiteRuntime.Failure("Empty table") }
        guard records.count <= 100_001, records.reduce(0, { $0 + $1.count }) <= 1_000_000,
              !first.contains(where: { $0.utf8.contains(0) }) else { throw SQLiteRuntime.Failure("Invalid or oversized table") }
        let width = records.lazy.map(\.count).max() ?? first.count
        guard width <= 256 else { throw SQLiteRuntime.Failure("Table exceeds 256 columns") }
        var names = Set<String>()
        columns = (0..<width).map { index in
            let original = index < first.count ? first[index] : ""
            let base = original.isEmpty ? "column_\(index + 1)" : original
            var name = base
            var number = 2
            while !names.insert(name.lowercased()).inserted {
                name = base + "_\(number)"
                number += 1
            }
            return name
        }
        rows = Array(records.dropFirst())
    }

    public init(csv: Data) throws {
        guard csv.count <= 8 * 1024 * 1024, var text = String(data: csv, encoding: .utf8), !text.utf8.contains(0) else {
            throw SQLiteRuntime.Failure("Expected a UTF-8 CSV file of at most 8 MiB")
        }
        if text.hasPrefix("\u{feff}") { text.removeFirst() }
        var records: [[String]] = [], row: [String] = []
        var field = "", quoted = false, closed = false, pending = false
        var cells = 0
        for ch in text {
            if quoted {
                if ch == "\"" { quoted = false; closed = true } else { field.append(ch) }
            } else if ch == "," {
                row.append(field); field = ""; closed = false; pending = true
            } else if ch == "\n" || ch == "\r" || ch == "\r\n" {
                row.append(field); records.append(row)
                cells += row.count
                try Task.checkCancellation()
                row = []; field = ""; closed = false; pending = false
            } else if ch == "\"", closed || field.isEmpty {
                if closed { field.append(ch) }
                quoted = true; closed = false; pending = true
            } else {
                guard !closed && ch != "\"" else { throw SQLiteRuntime.Failure("Invalid CSV quoting") }
                field.append(ch); pending = true
            }
            guard row.count <= 256, records.count <= 100_001, cells <= 1_000_000 else { throw SQLiteRuntime.Failure("Table is too large") }
        }
        guard !quoted else { throw SQLiteRuntime.Failure("Unterminated CSV field") }
        if pending { row.append(field); records.append(row) }
        try self.init(records: records)
    }
}
