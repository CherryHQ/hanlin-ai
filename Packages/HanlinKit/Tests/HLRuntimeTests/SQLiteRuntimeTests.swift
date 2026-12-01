import Foundation
import Testing
import HLRuntime

@Test func localSQLRunsMultipleStatementsAndSeparatesDatabases() async throws {
    let script = "create table t(n integer); insert into t values(2),(3); select sum(n) as total from t;"
    #expect(try await SQLiteRuntime.run(script) == "total\n5")
    await #expect(throws: SQLiteRuntime.Failure.self) { try await SQLiteRuntime.run("select * from t") }
}

@Test func quotedCSVAndMultipleTablesCanBeJoinedWithoutLosingIdentifiers() async throws {
    let sales = try SQLTable(csv: Data("\u{feff}id,amount,note\r\n001,12,\"a,b\"\r\n002,3,\"line\n\"\"two\"\"\"\r\n".utf8))
    let customers = try SQLTable(records: [["id", "name"], ["001", "A"], ["002", "B"]])
    #expect(sales.rows[1][2] == "line\n\"two\"")
    let result = try await SQLiteRuntime.run("select data.id, name, cast(amount as integer) as amount from data join data_2 using(id) order by amount desc", tables: [sales, customers])
    #expect(result == "id\tname\tamount\n001\tA\t12\n002\tB\t3")
    #expect(throws: SQLiteRuntime.Failure.self) { try SQLTable(csv: Data("a\n\"unterminated".utf8)) }
}

@Test func sqlHeadersAreQuotedAndMissingFieldsRemainNull() async throws {
    let table = try SQLTable(records: [["x", "X", "quote\"key"], ["1", "a"], ["2", "", "b"]])
    #expect(table.columns == ["x", "X_2", "quote\"key"])
    #expect(try await SQLiteRuntime.run("select count(\"quote\"\"key\") as count from data", tables: [table]) == "count\n1")
}

@Test func localSQLStopsLongQueriesAndRestrictsFileAccess() async throws {
    let loop = "with recursive seq(n) as (values(0) union all select n+1 from seq) select sum(n) from seq"
    do {
        _ = try await SQLiteRuntime.run(loop, timeout: .milliseconds(30))
        Issue.record("Query missed deadline")
    } catch let error as URLError { #expect(error.code == .timedOut) }
    let task = Task { try await SQLiteRuntime.run(loop) }
    try await Task.sleep(for: .milliseconds(20))
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    await #expect(throws: SQLiteRuntime.Failure.self) { try await SQLiteRuntime.run("attach database ':memory:' as extra") }
    #expect(try await SQLiteRuntime.run("select 42 as answer") == "answer\n42")
}

@Test func workbookRowsContinuePastTextPreviewAndStayBounded() async throws {
    let sequence = "with recursive seq(n) as (values(1) union all select n+1 from seq where n<1200) select n from seq;"
    let result = try await SQLiteRuntime.execute(sequence + " select 42")
    #expect(result.text.hasSuffix("…"))
    #expect(result.sheets.map(\.count) == [1201, 2])
    #expect(!result.workbookTooLarge)
    let large = try await SQLiteRuntime.execute("select zeroblob(3000000)")
    #expect(large.workbookTooLarge && large.sheets.isEmpty)
}
