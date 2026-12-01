import Testing
import HLFoundation

@Test func stoppingARunCancelsCurrentAndLateModelRounds() async {
    let scope = RunCancellation()
    let first = Task { try? await Task.sleep(for: .seconds(10)); return () }
    let nested = Task { try? await Task.sleep(for: .seconds(10)); return () }
    let firstID = scope.register(first)
    _ = scope.register(nested)
    scope.cancel()
    #expect(first.isCancelled && nested.isCancelled)
    scope.remove(firstID)
    let late = Task { try? await Task.sleep(for: .seconds(10)); return () }
    _ = scope.register(late)
    #expect(late.isCancelled)
    #expect(throws: CancellationError.self) { try scope.checkCancellation() }
    await first.value
    await nested.value
    await late.value
}

@Test func stoppingAnOldRunLeavesOtherTasksAlone() async {
    let previous = RunCancellation()
    let current = RunCancellation()
    let task = Task { try? await Task.sleep(for: .seconds(10)); return () }
    previous.remove(previous.register(task))
    _ = current.register(task)
    previous.cancel()
    #expect(!task.isCancelled && !current.isCancelled)
    current.cancel()
    await task.value
}
