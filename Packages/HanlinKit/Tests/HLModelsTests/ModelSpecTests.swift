import Foundation
import Testing
import HLModels

@Test func specsPreserveTokenLimitsRatesAndReasoningEfforts() throws {
    let raw = #"{"inputs":["text"],"outputs":["text"],"tools":false,"reasoning":true,"reasoningOptions":true,"contextWindow":200000,"maxOutput":100000,"cost":{"input":2,"output":8,"cache_read":0.5}}"#
    let spec = try JSONDecoder().decode(ModelSpec.self, from: Data(raw.utf8))
    #expect(spec.contextWindow == 200_000 && spec.maxOutput == 100_000)
    #expect(spec.cost?.input == 2 && spec.cost?.cacheRead == 0.5)
    #expect(spec.outputLimit(120_000) == 100_000)
    #expect(spec.outputLimit(0) == 0)
    #expect(ModelSpec.effort("medium", supported: ["low", "high", "max"]) == "low")
    #expect(ModelSpec.effort("low", supported: ["high"]) == "high")
    #expect(ModelSpec.effort("medium", supported: ["default", "none"]) == nil)
    #expect(ModelSpec.effort("medium", supported: nil) == "medium")
}

@Test func liveDirectoryOverridesBundledLimitOnlyForTheMatchingAccountAndEndpoint() throws {
    let raw = #"{"minClientVersion":1,"providers":{"CUSTOM":{"x":{"inputs":["text"],"outputs":["text"],"tools":false,"reasoning":true,"reasoningOptions":true,"maxOutput":100,"efforts":["high"]}}}}"#
    let store = ModelCatalogStore(bundled: try ModelCatalog.decode(Data(raw.utf8)),
                                  cache: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    let url = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    let other = try #require(URL(string: "https://other.example/v1/chat/completions"))
    let directory = try ProviderModelDirectory(company: "CUSTOM", format: .compatible, endpoint: url.absoluteString)
    let response = Data(#"{"data":[{"id":"x","name":"Example","context_length":1200,"top_provider":{"max_completion_tokens":512}},{"id":"new"}]}"#.utf8)
    let rows = try directory.decode(response, page: directory.url).models
    #expect(rows.map(\.id) == ["x", "new"])
    #expect(rows.first?.name == "Example" && rows.first?.contextWindow == 1200)
    store.recordDirectory(rows, company: "CUSTOM", endpoint: url, key: "account")
    #expect(store.outputLimit(900, company: "CUSTOM", model: "x", endpoint: other, key: "account") == 100)
    #expect(store.outputLimit(900, company: "CUSTOM", model: "x", endpoint: url, key: "another") == 100)
    #expect(store.outputLimit(900, company: "CUSTOM", model: "new", endpoint: url, key: "account") == 900)
    #expect(store.outputLimit(900, company: "CUSTOM", model: "x", endpoint: url, key: "account") == 512)
    let messages: [[String: Any]] = [["role": "user", "content": "test"]]
    let responses = try OpenAIResponses.request(endpoint: url, key: "account", model: "x", messages: messages, tools: [],
        maxTokens: 900, temperature: 0, topP: 0, reasoning: true, effort: 1, company: "CUSTOM", catalog: store)
    let anthropic = try AnthropicMessages.request(endpoint: url, key: "account", model: "x", messages: messages, tools: [],
        maxTokens: 900, temperature: 0, topP: 0, thinking: false, effort: 0, company: "CUSTOM", catalog: store)
    let gemini = try GeminiContent.request(endpoint: url, key: "account", model: "x", messages: messages, tools: [],
        maxTokens: 900, temperature: 0, topP: 0, thinking: true, effort: 1, company: "CUSTOM", catalog: store)
    for (request, field) in [(responses, "max_output_tokens"), (anthropic, "max_tokens"), (gemini, "maxOutputTokens")] {
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let config = body["generationConfig"] as? [String: Any] ?? body
        #expect(config[field] as? Int == 512)
        if field == "max_output_tokens" { #expect((body["reasoning"] as? [String: String])?["effort"] == "high") }
        if field == "maxOutputTokens" { #expect((config["thinkingConfig"] as? [String: Any])?["thinkingLevel"] as? String == "HIGH") }
    }
    store.recordDirectory([], company: "CUSTOM", endpoint: url, key: "account")
    #expect(store.outputLimit(900, company: "CUSTOM", model: "x", endpoint: url, key: "account") == 100)
}

@Test func aggregatorEffortAndOutputLimitsUseTheActualDirectoryShape() throws {
    let url = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    let samples = [
        ("POE", #"{"data":[{"id":"voice","metadata":{"display_name":"Voice"},"context_window":{"context_length":4096,"max_output_tokens":512},"parameters":[{"name":"reasoning_effort","schema":{"enum":["high"]}}]}]}"#),
        ("OPENROUTER", #"{"data":[{"id":"voice","name":"Voice","context_length":4096,"top_provider":{"max_completion_tokens":512},"reasoning":{"supported_efforts":["high"]}}]}"#)
    ]
    for (company, json) in samples {
        let directory = try ProviderModelDirectory(company: company, format: .compatible, endpoint: url.absoluteString)
        let rows = try directory.decode(Data(json.utf8), page: directory.url).models
        let row = try #require(rows.first)
        #expect(row.reportedMaxOutput == 512 && row.contextWindow == 4096 && row.name == "Voice")
        #expect(row.reportedEfforts == ["high"])
        let profile = ProviderProfile(company: company, model: row.id, reported: row)
        var body: [String: Any] = [:]
        profile.applyReasoningLength(to: &body, thinkingLength: 1)
        let effort = body["reasoning_effort"] as? String ?? (body["reasoning"] as? [String: String])?["effort"]
        #expect(effort == "high")
    }
}
