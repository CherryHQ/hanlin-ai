import Foundation
import HLModels
import Testing

@Test func miMoFiltersDocumentedRetirementsOnlyOnOfficialDirectory() throws {
    let retired = ["mimo-v2-flash", "mimo-v2-pro", "mimo-v2-omni", "mimo-v2-tts", "mimo-v2.5", "mimo-v2.5-pro"]
    let current = ["mimo-v2.6-flash", "mimo-v2.6-pro", "mimo-v2.6-pro-ultraspeed", "mimo-v2.5-asr",
                   "mimo-v2.5-tts", "mimo-v2.5-tts-voiceclone", "mimo-v2.5-tts-voicedesign", "future"]
    let ids = retired + current
    let payload = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
    let official = try ProviderModelDirectory(company: "MIMO", format: .anthropic, endpoint: "https://api.xiaomimimo.com/anthropic/v1/messages")
    #expect(official.url.absoluteString == "https://api.xiaomimimo.com/v1/models")
    #expect(try official.request(page: official.url, key: "test").value(forHTTPHeaderField: "Authorization") == "Bearer test")
    #expect(try official.decode(payload, page: official.url).models.map(\.id) == current)
    let proxy = try ProviderModelDirectory(company: "MIMO", format: .compatible, endpoint: "https://example.org/v1")
    #expect(try proxy.decode(payload, page: proxy.url).models.map(\.id) == ids)
    #expect(ProviderProfile(company: "MIMO", model: "mimo-v2.6-flash").tokenLimitField == "max_completion_tokens")
}

@Test func miMoResponsesExplicitlySwitchesDefaultThinkingOff() throws {
    let url = URL(string: "https://api.xiaomimimo.com/v1/chat/completions")!
    for enabled in [false, true] {
        let request = try OpenAIResponses.request(endpoint: url, key: "test", model: "mimo-v2.6-flash",
            messages: [["role": "user", "content": "hello"]], tools: [], maxTokens: 256,
            temperature: 0.5, topP: 0.8, reasoning: enabled, effort: 0, company: "MIMO")
        let data = try #require(request.httpBody)
        let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(body["reasoning"] as? [String: String] == ["effort": enabled ? "medium" : "none"])
        if enabled { #expect(body["temperature"] == nil && body["top_p"] == nil) }
    }
}
