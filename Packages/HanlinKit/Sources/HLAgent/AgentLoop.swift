/// Each step finishes its stream and its tools before the next model round starts.
public enum AgentLoop {
    public static func run<State>(initial: State, step: (State) async throws -> State?) async throws {
        var next: State? = initial
        while let current = next {
            try Task.checkCancellation()
            next = try await step(current)
        }
        try Task.checkCancellation()
    }
}
