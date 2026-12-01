import Testing
import HLModels

@Test func cosineUsesSharedDimensions() {
    #expect(Embeddings.cosineSimilarity([], [1]) == 0)
    #expect(Embeddings.cosineSimilarity([1, 0], [-1]) == -1)
}

@Test func highEffortUsesProviderSpecificParameters() {
    var openRouter: [String: Any] = [:]
    ProviderProfile(company: "OPENROUTER").applyReasoningLength(to: &openRouter, thinkingLength: 3)
    #expect(openRouter["reasoning"] as? [String: String] == ["effort": "high"])
    #expect(openRouter["reasoning_effort"] == nil)
    var doubao: [String: Any] = [:]
    ProviderProfile(company: "DOUBAO").applyReasoningLength(to: &doubao, thinkingLength: 3)
    #expect(doubao.isEmpty)
}
