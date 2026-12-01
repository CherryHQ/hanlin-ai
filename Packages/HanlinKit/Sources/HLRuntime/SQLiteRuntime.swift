import Foundation
import SQLite3
import HLDocuments

public enum SQLiteRuntime {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
    private final class Deadline {
        let end: ContinuousClock.Instant
        init(_ timeout: Duration) { end = .now + timeout }
        func check() throws {
            try Task.checkCancellation()
            guard ContinuousClock.now < end else { throw URLError(.timedOut) }
        }
    }

    /// Each execution has its own in-memory database. Imported rows are available in the table "data".
    public static func run(_ sql: String, tables: [SQLTable] = [], timeout: Duration = .seconds(10)) async throws -> String {
        try await execute(sql, tables: tables, timeout: timeout, captureWorkbook: false).text
    }

    public struct Output: Sendable {
        public let text: String
        public let sheets: [[[SpreadsheetValue]]]
        public let workbookTooLarge: Bool
    }

    public static func execute(_ sql: String, tables: [SQLTable] = [], timeout: Duration = .seconds(10),
                               captureWorkbook: Bool = true) async throws -> Output {
        try Task.checkCancellation()
        guard sql.utf8.count <= 1024 * 1024 else { throw Failure("SQL exceeds 1 MiB") }
        guard !sql.utf8.contains(0) else { throw Failure("SQL contains a null character") }
        var handle: OpaquePointer?
        let status = sqlite3_open(":memory:", &handle)
        defer { sqlite3_close(handle) }
        guard status == SQLITE_OK, let db = handle else { throw Failure("Could not open SQLite") }
        let deadline = Deadline(timeout)
        return try withExtendedLifetime(deadline) {
            sqlite3_progress_handler(db, 1000, { ptr in
                guard let ptr else { return 1 }
                let timer = Unmanaged<Deadline>.fromOpaque(ptr).takeUnretainedValue()
                return Task.isCancelled || ContinuousClock.now >= timer.end ? 1 : 0
            }, Unmanaged.passUnretained(deadline).toOpaque())
            defer { sqlite3_progress_handler(db, 0, nil, nil) }
            try exec("PRAGMA temp_store=MEMORY; PRAGMA max_page_count=8192", db)
            sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 4 * 1024 * 1024)
            sqlite3_limit(db, SQLITE_LIMIT_SQL_LENGTH, 1024 * 1024)
            sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
            sqlite3_limit(db, SQLITE_LIMIT_COLUMN, 256)
            sqlite3_set_authorizer(db, { _, action, _, arg, _, _ in
                switch action {
                case SQLITE_ATTACH, SQLITE_DETACH, SQLITE_PRAGMA, SQLITE_CREATE_VTABLE, SQLITE_DROP_VTABLE:
                    return SQLITE_DENY
                case SQLITE_FUNCTION:
                    if let arg, ["load_extension", "readfile", "writefile"].contains(String(cString: arg).lowercased()) { return SQLITE_DENY }
                    return SQLITE_OK
                default: return SQLITE_OK
                }
            }, nil)
            for (index, table) in tables.enumerated() {
                try insert(table, name: tableName(at: index), into: db, deadline: deadline)
            }
            var lines: [String] = [], length = 0, truncated = false
            var sheets: [[[SpreadsheetValue]]] = []
            var workbookTooLarge = false, workbookBytes = 0, workbookCells = 0
            func append(_ cells: [String], storageBytes: @autoclosure () -> Int = 0, values: @autoclosure () -> [SpreadsheetValue]) {
                let bytes = cells.reduce(0) { $0 + $1.utf8.count + 1 }
                if !truncated {
                    if length + bytes > 65536 || lines.count >= 1000 { truncated = true }
                    else {
                        length += bytes
                        lines.append(cells.joined(separator: "\t"))
                    }
                }
                if captureWorkbook && !workbookTooLarge {
                    workbookBytes += max(bytes, storageBytes())
                    workbookCells += cells.count
                    if workbookBytes > 2 * 1024 * 1024 || workbookCells > 100_000 {
                        workbookTooLarge = true
                        sheets.removeAll()
                    } else { sheets[sheets.count - 1].append(values()) }
                }
            }
            try sql.withCString { start in
                var cursor: UnsafePointer<CChar>? = start
                while let current = cursor, current.pointee != 0 {
                    try deadline.check()
                    var stmt: OpaquePointer?
                    let prepared = sqlite3_prepare_v2(db, current, -1, &stmt, &cursor)
                    defer { sqlite3_finalize(stmt) }
                    guard prepared == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
                    guard let stmt else { continue }
                    let columns = sqlite3_column_count(stmt)
                    if columns > 0 && (!truncated || (captureWorkbook && !workbookTooLarge)) {
                        let headers = (0..<columns).map { String(cString: sqlite3_column_name(stmt, $0)) }
                        if captureWorkbook && !workbookTooLarge { sheets.append([]) }
                        append(headers, values: headers.map(SpreadsheetValue.text))
                    }
                    var step = sqlite3_step(stmt)
                    while step == SQLITE_ROW {
                        if !truncated || (captureWorkbook && !workbookTooLarge) {
                            let types = captureWorkbook && !workbookTooLarge ? (0..<columns).map { sqlite3_column_type(stmt, $0) } : []
                            let cells = (0..<columns).map { cell(stmt, $0) }
                            append(cells, storageBytes: (0..<columns).reduce(0) { $0 + Int(sqlite3_column_bytes(stmt, $1)) }, values: (0..<columns).map { column in
                                switch types[Int(column)] {
                                case SQLITE_INTEGER: return .integer(sqlite3_column_int64(stmt, column))
                                case SQLITE_FLOAT: return .real(sqlite3_column_double(stmt, column))
                                case SQLITE_NULL: return .empty
                                case SQLITE_BLOB:
                                    guard let bytes = sqlite3_column_blob(stmt, column) else { return .blob(Data()) }
                                    return .blob(Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, column))))
                                case SQLITE_TEXT where sqlite3_column_bytes(stmt, column) > 65536:
                                    return .text(String(decoding: UnsafeBufferPointer(start: sqlite3_column_text(stmt, column), count: Int(sqlite3_column_bytes(stmt, column))), as: UTF8.self))
                                default: return .text(cells[Int(column)])
                                }
                            })
                        }
                        step = sqlite3_step(stmt)
                    }
                    try deadline.check()
                    guard step == SQLITE_DONE else { throw Failure(String(cString: sqlite3_errmsg(db))) }
                }
            }
            if truncated { lines.append("…") }
            return Output(text: lines.joined(separator: "\n"), sheets: sheets, workbookTooLarge: workbookTooLarge)
        }
    }

    private static func exec(_ sql: String, _ db: OpaquePointer) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
    }

    public static func tableName(at index: Int) -> String { index == 0 ? "data" : "data_\(index + 1)" }

    private static func insert(_ table: SQLTable, name: String, into db: OpaquePointer, deadline: Deadline) throws {
        let columns = table.columns.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\" TEXT" }
        try exec("CREATE TABLE \(name) (" + columns.joined(separator: ",") + ")", db)
        let sql = "INSERT INTO \(name) VALUES (" + Array(repeating: "?", count: columns.count).joined(separator: ",") + ")"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure(String(cString: sqlite3_errmsg(db))) }
        defer { sqlite3_finalize(stmt) }
        try exec("BEGIN", db)
        for row in table.rows {
            try deadline.check()
            for (index, value) in row.enumerated() {
                let rc = value.withCString { sqlite3_bind_text(stmt, Int32(index + 1), $0, Int32(value.utf8.count),
                                                               unsafeBitCast(-1, to: sqlite3_destructor_type.self)) }
                guard rc == SQLITE_OK else { throw Failure(String(cString: sqlite3_errmsg(db))) }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure(String(cString: sqlite3_errmsg(db))) }
            sqlite3_reset(stmt)
            sqlite3_clear_bindings(stmt)
        }
        try exec("COMMIT", db)
    }

    private static func cell(_ statement: OpaquePointer, _ column: Int32) -> String {
        switch sqlite3_column_type(statement, column) {
        case SQLITE_NULL: return "NULL"
        case SQLITE_BLOB: return "BLOB (\(sqlite3_column_bytes(statement, column)) bytes)"
        default:
            guard let ptr = sqlite3_column_text(statement, column) else { return "" }
            let bytes = UnsafeBufferPointer(start: ptr, count: Int(sqlite3_column_bytes(statement, column)))
            return String(decoding: bytes.prefix(65536), as: UTF8.self) + (bytes.count > 65536 ? "…" : "")
        }
    }
}
