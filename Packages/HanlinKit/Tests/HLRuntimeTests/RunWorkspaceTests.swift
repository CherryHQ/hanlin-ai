import Foundation
import Testing
import HLRuntime

@Test func workspaceReopensCompleteRunsWithSeparateSourceOutputAndPlot() async throws {
    let fm = FileManager.default
    let documents = fm.temporaryDirectory.appending(component: UUID().uuidString)
    try fm.createDirectory(at: documents, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: documents) }
    let workspace = RunWorkspace(documents: documents)
    let plot = Data([137, 80, 78, 71])
    let receipt = try await workspace.save(language: .python, source: "print(42)", text: "42", png: plot, isError: false)
    let restored = try JSONDecoder().decode(RunWorkspace.Receipt.self, from: JSONEncoder().encode(receipt))
    let value = try await RunWorkspace(documents: documents).load(restored)
    #expect(value.text == "42" && value.png == plot)
    #expect(restored.matches(language: "python", source: "print(42)"))
    #expect(!restored.matches(language: "python", source: "print(0)"))
    let path = documents.appending(path: "Workspaces/" + receipt.id.uuidString)
    #expect(try String(contentsOf: path.appending(component: "source.py"), encoding: .utf8) == "print(42)")
    let other = try await workspace.save(language: .sql, source: "bad query", text: "error", png: nil, isError: true)
    #expect(other.isError && other.id != restored.id)
    #expect(try await workspace.load(restored).text == "42")
}

@Test func workspaceRejectsRedirectedRootsAndFiles() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(component: UUID().uuidString)
    let outside = base.appending(component: "outside")
    try fm.createDirectory(at: outside, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let root = base.appending(component: "Workspaces")
    try fm.createSymbolicLink(at: root, withDestinationURL: outside)
    let store = RunWorkspace(documents: base)
    await #expect(throws: (any Error).self) {
        try await store.save(language: .sql, source: "", text: "x", png: nil, isError: false)
    }
    #expect(try fm.contentsOfDirectory(atPath: outside.path).isEmpty)
    try fm.removeItem(at: root)
    let receipt = try await store.save(language: .sql, source: "", text: "x", png: nil, isError: false)
    let output = root.appending(path: receipt.id.uuidString + "/output.txt")
    try fm.removeItem(at: output)
    try fm.createSymbolicLink(at: output, withDestinationURL: outside)
    await #expect(throws: (any Error).self) { try await store.load(receipt) }
}

@Test func importedFileAndItsRunCanBeRecoveredByReference() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(component: UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let workspace = RunWorkspace(documents: base)
    let bytes = Data("id,amount\n001,42\n".utf8)
    let input = try await workspace.saveInput(bytes, name: "sales.csv", format: .csv)
    let run = try await workspace.save(language: .sql, source: "select amount from data", text: "42", png: nil, isError: false, input: input)
    let reference = base.appending(path: "Workspaces/" + run.id.uuidString + "/input.json")
    let restored = try JSONDecoder().decode(RunWorkspace.Input.self, from: Data(contentsOf: reference))
    #expect(restored == input)
    let csv = try await RunWorkspace(documents: base).loadInput(restored)
    #expect(try SQLTable(csv: csv).rows == [["001", "42"]])
}

@Test func workspaceOutputCatalogFindsLegacyRunsAndSkipsInputsAndLinks() async throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appending(component: UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: base) }
    let workspace = RunWorkspace(documents: base)
    #expect(try await workspace.outputs().isEmpty)
    let legacy = try await workspace.save(language: .python, source: "print(1)", text: "1", png: Data([1]), isError: false)
    let titled = try await workspace.save(language: .sql, source: "select 2", text: "2", png: nil, isError: false, title: "季度统计")
    _ = try await workspace.saveInput(Data(), name: "input.csv", format: .csv)
    _ = try await workspace.saveToolOutput("tool output")
    let root = base.appending(component: "Workspaces")
    try fm.createSymbolicLink(at: root.appending(component: UUID().uuidString), withDestinationURL: root.appending(component: legacy.id.uuidString))
    let outputs = try await workspace.outputs()
    #expect(outputs.count == 3)
    #expect(outputs.first { $0.id == legacy.id }?.language == .python)
    #expect(outputs.first { $0.id == titled.id }?.title == "季度统计")
    let loaded = try await workspace.openOutput(legacy.id)
    #expect(loaded.text == "1" && loaded.png == Data([1]))
    try fm.removeItem(at: root.appending(component: legacy.id.uuidString))
    #expect(try await workspace.outputs().count == 2)
}
