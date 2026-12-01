import Testing
import HLTools

@Test @MainActor func grantsAndRefusalsAreScopedToTheToolAndTheRun() async throws {
    let permissions = RunWritePermissions()
    let grant = try await permissions.allows(.createCanvas) { true }
    let repeatGrant = try await permissions.allows(.createCanvas) { Issue.record("Duplicate prompt"); return false }
    let decline = try await permissions.allows(.editCanvas) { false }
    let repeatDecline = try await permissions.allows(.editCanvas) { Issue.record("Duplicate prompt"); return true }
    let newRun = try await RunWritePermissions().allows(.createCanvas) { false }
    #expect(grant && repeatGrant && !decline && !repeatDecline && !newRun)
    #expect(RunWriteTool(rawValue: "write_system_event") == nil)
    #expect(RunWriteTool(rawValue: "retrieve_memory") == nil)
}

@Test @MainActor func cancellingDuringApprovalDoesNotGrantTheTool() async throws {
    let permissions = RunWritePermissions()
    let pending = Task {
        try await permissions.allows(.saveMemory) {
            withUnsafeCurrentTask { $0?.cancel() }
            return true
        }
    }
    await #expect(throws: CancellationError.self) { try await pending.value }
    let nextDecision = try await permissions.allows(.saveMemory) { false }
    #expect(!nextDecision)
}
