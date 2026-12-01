import Foundation
import Testing
import HLModels

@Test func chatOverridesAreModelSpecificAndNativeImagesKeepMIME() throws {
    let entry: [String: Any] = ["inputs": ["image"], "outputs": ["text"], "tools": false, "reasoning": true,
        "reasoningOptions": true, "compat": ["imageEncoding": "dataURL", "systemRole": "developer",
            "thinkingFormat": "enableThinking", "tokenLimit": "max_completion_tokens"]]
    let data = try JSONSerialization.data(withJSONObject: ["minClientVersion": 1, "providers": ["ZHIPUAI": ["custom": entry]]])
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ModelCatalogStore(bundled: try ModelCatalog.decode(data), cache: cache)
    let profile = ProviderProfile(company: "zhipuai", model: "custom", catalog: store)
    #expect(profile.systemRole == "developer")
    #expect(profile.tokenLimitField == "max_completion_tokens")
    #expect(profile.imageURLValue(base64String: "AA==", mimeType: "image/png")["url"] as? String == "data:image/png;base64,AA==")
    var body: [String: Any] = [:], history: [[String: Any]] = []
    try profile.applyReasoningToggle(to: &body, ifThink: false, finalFormattedMessages: &history)
    #expect(body["enable_thinking"] as? Bool == false)
    let legacy = ProviderProfile(company: "ZHIPUAI", model: "another", catalog: store)
    #expect(legacy.imageURLValue(base64String: "AA==")["url"] as? String == "AA==")
    for format: ModelWireFormat in [.anthropic, .responses, .gemini] {
        let native = ProviderProfile(company: "ZHIPUAI", model: "another", format: format, catalog: store)
        #expect(native.imageURLValue(base64String: "AA==")["url"] as? String == "data:image/jpeg;base64,AA==")
    }
}

@Test func anthropicCompatibilityBudgetFitsActualChatLimit() throws {
    let profile = ProviderProfile(company: "ANTHROPIC")
    var body: [String: Any] = ["max_tokens": 2048, "temperature": 0.7], history: [[String: Any]] = []
    try profile.applyReasoningToggle(to: &body, ifThink: true, effort: 3, finalFormattedMessages: &history)
    #expect((body["thinking"] as? [String: Any])?["budget_tokens"] as? Int == 2047)
    #expect(body["think"] == nil && body["temperature"] == nil)
    body["max_tokens"] = 1024
    #expect(throws: (any Error).self) { try profile.applyReasoningToggle(to: &body, ifThink: true, finalFormattedMessages: &history) }
}

private final class OptimizerFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "optimizer.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let payload: String
        switch url.lastPathComponent {
        case "completions": payload = #"{"choices":[{"message":{"content":"OK"},"finish_reason":"stop"}]}"#
        case "responses": payload = "data:" + #"{"type":"response.output_text.delta","delta":"OK"}"# + "\n\ndata:" + #"{"type":"response.completed","response":{"output":[]}}"# + "\n\n"
        case "messages": payload = "data:" + #"{"type":"error","error":{"message":"fixture denied"}}"# + "\n\n"
        default: payload = "data:" + #"{"candidates":[{"content":{"parts":[{"text":"OK"}]},"finishReason":"STOP"}]}"# + "\n\n"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func backgroundOperationsUseSelectedTransportAndPropagateNativeErrors() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [OptimizerFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let endpoint = try #require(URL(string: "https://optimizer.test/v1/chat/completions"))
    func complete(_ format: ModelWireFormat) async throws -> String {
        try await ModelTextStream.complete(format: format, endpoint: endpoint, key: "fixture", company: "CUSTOM", model: "example",
            messages: [["role": "user", "content": "Hello"]], temperature: 0.5, disableReasoning: false, session: session)
    }
    for format: ModelWireFormat in [.chat, .responses, .gemini] { #expect(try await complete(format) == "OK") }
    await #expect(throws: (any Error).self) { try await complete(.anthropic) }
}

@Test func olderAndCurrentOpenAIChatModelsUseTheirConfiguredInstructionRoles() throws {
    let catalog = try #require(ModelCatalog.bundled)
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ModelCatalogStore(bundled: catalog, cache: cache)
    #expect(ProviderProfile(company: "OPENAI", model: "gpt-4o", catalog: store).systemRole == "system")
    #expect(ProviderProfile(company: "OPENAI", model: "o3", catalog: store).systemRole == "developer")
}
