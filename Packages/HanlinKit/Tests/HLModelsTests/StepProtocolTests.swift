import Foundation
import Testing
import HLModels

@Test func stepCatalogExcludesOnlyDocumentedFirstPartyRetirements() throws {
    let ids = ["step-2-mini", "step-2x-large", "step-3", "step-3.7-flash", "step-1o-turbo-vision", "future"]
    let payload = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
    for (company, endpoint, expected) in [
        ("STEP", "https://api.stepfun.com/v1/messages", Array(ids.suffix(3))),
        ("CUSTOM", "https://proxy.example/v1/messages", ids)
    ] {
        let directory = try ProviderModelDirectory(company: company, format: .anthropic, endpoint: endpoint)
        #expect(try directory.decode(payload, page: directory.url).models.map(\.id) == expected)
        if company == "STEP" {
            let request = try directory.request(page: directory.url, key: "fixture")
            #expect(request.url?.path == "/v1/models" && request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        }
    }
    #expect(!RetiredModelIDs.contains(company: "STEP", model: "step-3-preview"))
}

@Test func stepChatAndMessagesSendOnlySupportedEfforts() throws {
    let url = URL(string: "https://api.stepfun.com/v1/chat/completions")!
    for (model, levels) in [
        ("step-3.7-flash", [0,1,2,3]), ("step-5-preview", [0,1,2,3]),
        ("step-3.5-flash-2603", [0,1,3]), ("step-3.5-flash", [])
    ] {
        let rule = try #require(StepModelRules(company: "STEP", model: model))
        #expect(rule.levels == levels)
        let profile = ProviderProfile(company: "STEP", model: model)
        for level in 0...3 {
            let expected = levels.contains(level) && level > 0 ? ["","low","medium","high"][level] : nil
            var history: [[String: Any]] = [["role": "user", "content": "question"]]
            var chat: [String: Any] = [:]
            profile.configureChatOutput(&chat)
            try profile.applyReasoningToggle(to: &chat, ifThink: false, finalFormattedMessages: &history)
            profile.applyReasoningLength(to: &chat, thinkingLength: level)
            #expect(chat["reasoning_format"] as? String == "deepseek-style")
            #expect(chat["reasoning_effort"] as? String == expected && chat["thinking"] == nil)
            #expect(history[0]["content"] as? String == "question")
            let request = try AnthropicMessages.request(endpoint: url, key: "fixture", model: model, messages: history,
                tools: [], maxTokens: 256, temperature: 0, topP: 0, thinking: true, effort: level, company: "STEP")
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((body["output_config"] as? [String: String])?["effort"] == expected && body["thinking"] == nil)
            #expect(request.url?.path == "/v1/messages" && request.value(forHTTPHeaderField:"Authorization") == "Bearer fixture")
        }
    }
}
