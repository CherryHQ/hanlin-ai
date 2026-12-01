import Foundation
import HLFoundation
import HLTools
import Testing

@Test @MainActor func stopWhileAwaitingApprovalRejectsThePendingWriteAndQueuedWrites() async throws {
    let run = RunCancellation()
    let gate = ToolApprovalGate<String>()
    var writes: [String] = []
    func pendingID() async throws -> UUID {
        let deadline = ContinuousClock.now + .seconds(3)
        while gate.request == nil && ContinuousClock.now < deadline { await Task.yield() }
        return try #require(gate.request?.id)
    }
    let producer = Task {
        for value in ["first", "queued"] {
            do {
                try run.checkCancellation()
                guard await gate.ask(value) else { continue }
                try run.checkCancellation()
                writes.append(value)
            } catch { break }
        }
    }
    _ = run.register(producer)
    let id = try await pendingID()
    run.cancel()
    await producer.value
    #expect(writes.isEmpty && gate.request == nil)

    let fresh = Task { await gate.ask("next run") }
    let nextID = try await pendingID()
    gate.resolve(true, for: id)
    #expect(gate.request?.id == nextID)
    gate.resolve(true, for: nextID)
    #expect(await fresh.value)
}
