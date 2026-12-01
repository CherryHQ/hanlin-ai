import Foundation
import HLDocuments
import HLRuntime
import XCTest
@testable import AI_Hanlin

final class FileExtractionTests: XCTestCase {
    func testExtractionDistinguishesAnErrorFromDocumentText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let message = "不支持的文件类型：unknown"
        let text = folder.appendingPathComponent("note.txt")
        try Data(message.utf8).write(to: text)
        let content = try await extractContent(from: text)
        XCTAssertEqual(content, message)
        let unknown = folder.appendingPathComponent("note.unknown")
        try Data(message.utf8).write(to: unknown)
        do {
            _ = try await extractContent(from: unknown)
            XCTFail("Unsupported format was reported as document content")
        } catch {
            XCTAssertEqual(error.localizedDescription, message)
        }
    }

    func testWorkbookWithoutSharedStringsAndBrokenReference() async throws {
        let bundle = Bundle(for: Self.self)
        let valid = try XCTUnwrap(bundle.url(forResource: "InlineAgenda", withExtension: "xlsx"))
        let output = try await extractContent(from: valid)
        XCTAssertEqual(output, "Agenda\t12")
        let broken = try XCTUnwrap(bundle.url(forResource: "BrokenStringReference", withExtension: "xlsx"))
        do {
            _ = try await extractContent(from: broken)
            XCTFail("Invalid shared-string reference must fail extraction")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("共享字符串"))
        }
    }

    func testSQLImportPreservesSheetOrderAndSparseCells() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "MeetingTables", withExtension: "xlsx"))
        let imported = try await SQLTableImport.load(url, persist: false)
        XCTAssertEqual(imported.tables.map(\.title), ["Agenda", "Costs"])
        let agenda = try XCTUnwrap(imported.tables.first?.table)
        XCTAssertEqual(agenda.columns, ["Item", "column_2", "Owner"])
        XCTAssertEqual(agenda.rows, [["Review", "", "Chen"]])
        XCTAssertEqual(imported.tables.last?.table.rows, [["42"]])
    }

    func testWordTranscriptCanBeReimportedAsChatAttachment() async throws {
        let data = try WordDocument.transcript(title: "会议", messages: [
            (speaker: "用户", text: "  <议题> & QA\r\n条目\t1"), (speaker: "助手", text: "Done 😀")
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".docx")
        defer { try? FileManager.default.removeItem(at: url) }
        try data.write(to: url)
        let text = try await extractContent(from: url)
        XCTAssertEqual(text, "会议\n用户\n  <议题> & QA\n条目\t1\n助手\nDone 😀")
    }

    func testSQLiteWorkbookSurvivesWorkspaceReloadAndTableImport() async throws {
        let result = try await SQLiteRuntime.execute("select '=1+1' as note, char(9)||'x'||char(10) as lines, 9223372036854775807 as id; select 5.25 as cost, null as missing, x'00FF' as bytes")
        let data = try SpreadsheetExport.workbook(result.sheets)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let workspace = RunWorkspace(documents: folder)
        let receipt = try await workspace.save(language: .sql, source: "query", text: result.text, png: nil, isError: false, workbook: data)
        let restored = try await workspace.load(receipt)
        let url = folder.appendingPathComponent("queries.xlsx")
        try XCTUnwrap(restored.workbook).write(to: url)
        let imported = try await SQLTableImport.load(url, persist: false)
        XCTAssertEqual(imported.tables.map(\.title), ["Result 1", "Result 2"])
        XCTAssertEqual(imported.tables[0].table.rows, [["=1+1", "\tx\n", "9223372036854775807"]])
        XCTAssertEqual(imported.tables[1].table.rows, [["5.25", "", "0x00FF"]])
    }

    func testPowerPointReadsDisplayedSlideOrder() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "ReorderedSlides", withExtension: "pptx"))
        let text = try await extractContent(from: url)
        XCTAssertEqual(text, "First & second\nNext paragraph\n\nConclusion")
    }

    func testSkillImportReadsOnlySelectedRepositoryFolder() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "RepositorySkills", withExtension: "zip"))
        let data = try Data(contentsOf: url)
        XCTAssertThrowsError(try SkillPackageLoader.unpack(data))
        let skill = try SkillPackageLoader.unpack(data, repositoryPath: "skills/agenda")
        XCTAssertEqual(skill.document.name, "agenda")
        XCTAssertEqual(Set(skill.files.keys), ["SKILL.md", "references/议程.txt"])
        XCTAssertEqual(skill.files["references/议程.txt"], Data("agenda notes".utf8))
    }

    func testHTMLAttachmentUsesArticleText() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".html")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("<nav>menu</nav><article><h1>Meeting</h1><p>A &amp; B</p></article><script>ignored()</script>".utf8).write(to: url)
        let text = try await extractContent(from: url)
        XCTAssertEqual(text, "Meeting\nA & B")
    }
}
