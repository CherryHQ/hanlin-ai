import HLAgent
import Testing

@Test func agentLoopCarriesEveryRoundResultUntilCompletion() async throws {
    var rounds = 0
    try await AgentLoop.run(initial: 0) { round in
        #expect(round == rounds)
        rounds += 1
        return round == 511 ? nil : round + 1
    }
    #expect(rounds == 512)
}

@Test func cancellationAfterToolCompletionPreventsAnotherRound() async {
    let task = Task {
        var rounds = 0
        do {
            try await AgentLoop.run(initial: 0) { round in
                rounds += 1
                withUnsafeCurrentTask { $0?.cancel() }
                return round + 1
            }
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            #expect(rounds == 1)
        } catch { Issue.record("Unexpected error") }
    }
    await task.value
}
