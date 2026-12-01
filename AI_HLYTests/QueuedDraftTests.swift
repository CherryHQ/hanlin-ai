import Foundation
import SwiftData
import XCTest
@testable import AI_Hanlin

@MainActor
final class QueuedDraftTests: XCTestCase {
    func testInterruptedRunRecoversOnceAlongsideExistingDraft() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let config = ModelConfiguration(url: url.appendingPathComponent("history.store"), cloudKitDatabase: .none)
        let container = try ModelContainer(for: ChatRecords.self, ChatMessages.self, configurations: config)
        let owner = UUID()
        do {
            let context = ModelContext(container)
            let record = ChatRecords(name: "Test", type: "chat", input: "draft")
            context.insert(record)
            try record.checkpointInputs(["first", "second"], owner: owner)
            try record.recoverInterruptedInputs()
            XCTAssertEqual(record.input, "draft")
            // Simulate a checkpoint written by a previous app process.
            let data = try XCTUnwrap(record.queuedDraftData)
            var archive = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: [String: Any]])
            archive[owner.uuidString]?["process"] = UUID().uuidString
            record.queuedDraftData = try PropertyListSerialization.data(fromPropertyList: archive, format: .binary, options: 0)
            try context.save()
        }
        let context = ModelContext(container)
        let record = try XCTUnwrap(context.fetch(FetchDescriptor<ChatRecords>()).first)
        try record.recoverInterruptedInputs()
        XCTAssertEqual(record.input, "first\n\nsecond\n\ndraft")
        XCTAssertNil(record.queuedDraftData)
        try record.recoverInterruptedInputs()
        XCTAssertEqual(record.input, "first\n\nsecond\n\ndraft")
    }
}
