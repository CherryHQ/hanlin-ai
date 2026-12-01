import Foundation
import Testing
import HLModels

@Test func miniMaxPayAsYouGoDirectoryKeepsMusicAndProxyIDs() throws {
    let url = "https://api.minimax.cn/v1/chat/completions"
    let rows = Data(#"{"data":[{"id":"MiniMax-M2"},{"id":"MiniMax-M2.7-highspeed"},{"id":"MiniMax-M3.1-Flash","display_name":"Flash"},{"id":"music-3.0"},{"id":"new"}],"has_more":true,"last_id":"new"}"#.utf8)
    for format: ProviderModelDirectory.Format in [.compatible, .anthropic] {
        let catalog = try ProviderModelDirectory(company:"MINIMAX",format:format,endpoint:url)
        let anthropic = format == .anthropic
        #expect(catalog.url.path == (anthropic ? "/anthropic/v1/models" : "/v1/models"))
        let page = try catalog.decode(rows, page:catalog.url)
        #expect(page.models.map(\.id) == ["MiniMax-M3.1-Flash","music-3.0","new"])
        if anthropic {
            let next = try #require(page.next)
            #expect(next.query == "after_id=new")
            #expect(try catalog.request(page:next,key:"fixture").value(forHTTPHeaderField:"x-api-key") == "fixture")
        }
    }
    let proxy = try ProviderModelDirectory(company:"CUSTOM",format:.compatible,endpoint:"https://example.org/v1/chat/completions")
    #expect(try proxy.decode(rows,page:proxy.url).models.count == 5)
}

@Test func miniMaxEffortSwitchAndStructuredOutputUseEachWireFormat() throws {
    let url = URL(string:"https://api.minimax.cn/v1/chat/completions")!
    var history: [[String:Any]] = [["role":"user","content":"test"]]
    for model in ["MiniMax-M3","MiniMax-M3.1-Flash"] {
        let flash = model.hasSuffix("Flash")
        let profile = ProviderProfile(company:"MINIMAX",model:model)
        #expect(!profile.allowsTopP && !profile.allowsTemperature)
        #expect(profile.tokenLimitField == "max_completion_tokens")
        for enabled in [false,true] {
            for level in 0...5 {
                let expected: String? = [nil,"low","medium","high","xhigh","max"][level]
                var chat: [String:Any] = [:]
                profile.configureChatOutput(&chat)
                try profile.applyReasoningToggle(to:&chat,ifThink:enabled,finalFormattedMessages:&history)
                profile.applyReasoningLength(to:&chat,thinkingLength:level)
                #expect(chat["reasoning_split"] as? Bool == true && chat["reasoning_effort"] as? String == (flash ? expected : nil))
                #expect((chat["thinking"] as? [String:String])?["type"] == (flash ? nil : (enabled ? "adaptive" : "disabled")))
                let responses = try OpenAIResponses.request(endpoint:url,key:"k",model:model,messages:history,tools:[],maxTokens:900,temperature:0.5,topP:0.5,reasoning:enabled,effort:level,company:"MINIMAX")
                let messages = try AnthropicMessages.request(endpoint:url,key:"k",model:model,messages:history,tools:[],maxTokens:900,temperature:0.5,topP:0.5,thinking:enabled,effort:level,company:"MINIMAX")
                #expect(responses.url?.path == "/v1/responses" && messages.url?.path == "/anthropic/v1/messages")
                #expect(messages.value(forHTTPHeaderField:"Authorization") == "Bearer k")
                let r = try mmBody(responses), a = try mmBody(messages)
                #expect((r["reasoning"] as? [String:String])?["effort"] == (flash ? expected : (enabled ? "high" : "none")))
                #expect((a["output_config"] as? [String:String])?["effort"] == (flash ? expected : nil))
                #expect((a["thinking"] as? [String:String])?["type"] == (flash || enabled ? "adaptive" : "disabled"))
                #expect(r["include"] == nil && a["temperature"] == nil && r["top_p"] == nil)
            }
        }
    }
    #expect(history.first?["content"] as? String == "test")
}

private func mmBody(_ request: URLRequest) throws -> [String:Any] {
    let data = try #require(request.httpBody)
    return try #require(try JSONSerialization.jsonObject(with:data) as? [String:Any])
}
