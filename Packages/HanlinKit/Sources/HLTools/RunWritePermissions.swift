/// Each capability is authorized independently for one model run.
public enum RunWriteTool: String, Sendable {
    case saveMemory = "save_memory"
    case updateMemory = "update_memory"
    case createKnowledge = "create_knowledge_document"
    case createWebView = "create_web_view"
    case createCanvas = "create_canvas"
    case editCanvas = "edit_canvas"
}

@MainActor
public final class RunWritePermissions {
    private var decisions: [RunWriteTool: Bool] = [:]

    public nonisolated init() {}

    public func allows(_ tool: RunWriteTool, ask: @MainActor () async -> Bool) async throws -> Bool {
        try Task.checkCancellation()
        if let previous = decisions[tool] { return previous }
        let decision = await ask()
        try Task.checkCancellation()
        decisions[tool] = decision
        return decision
    }
}
