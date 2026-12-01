import Foundation
import Testing
import HLModels

@Test func kimiChinaCatalogPreservesGrandfatheredAndUnrecognizedModels() throws {
    let url = "https://api.moonshot.cn/v1/chat/completions"
    let directory = try ProviderModelDirectory(company:"KIMI", format:.anthropic, endpoint:url)
    let get = try directory.request(page: directory.url, key: "fixture")
    #expect(get.url?.path == "/v1/models" && get.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    let data = Data(#"{"data":[{"id":"kimi-k2-0905-preview"},{"id":"kimi-k2.6"},{"id":"kimi-k2.7-code-highspeed"},{"id":"kimi-k3.1-pro","supports_image_in":true,"supports_reasoning":true},{"id":"future","supports_image_in":false,"supports_video_in":true,"supports_reasoning":false}]}"#.utf8)
    let rows = try directory.decode(data, page: directory.url).models
    #expect(rows.map(\.id) == ["kimi-k2.6","kimi-k2.7-code-highspeed","kimi-k3.1-pro","future"])
    #expect(rows[0].reasoningControl == true && rows[1].reasoningControl == false)
    #expect(rows[2].reasoningControl == false && rows[2].inputs?.contains("image") == true)
    #expect(rows[3].reasoning == false && rows[3].inputs == ["text","video"])
    let proxy = try ProviderModelDirectory(company:"OPENROUTER",format:.compatible,endpoint:"https://proxy.example/v1/chat/completions")
    #expect(try proxy.decode(data, page: proxy.url).models.count == 5)
}

@Test func kimiThinkingAndSamplingFollowTheSelectedModelAcrossProtocols() throws {
    let endpoint = URL(string: "https://api.moonshot.cn/v1/chat/completions")!
    var history: [[String: Any]] = [["role":"user","content":"question"]]
    for model in ["kimi-k3","kimi-k3.1-pro","kimi-k3.1-pro-highspeed"] {
        let profile = ProviderProfile(company:"KIMI",model:model)
        #expect(!profile.allowsTemperature && !profile.allowsTopP)
        for level in 0...3 {
            let expected: String? = [nil, "low", "high", "max"][level]
            var chat: [String:Any] = [:]
            try profile.applyReasoningToggle(to:&chat, ifThink:false, finalFormattedMessages:&history)
            profile.applyReasoningLength(to:&chat, thinkingLength:level)
            #expect(chat["thinking"] == nil && chat["reasoning_effort"] as? String == expected)
            #expect(history[0]["content"] as? String == "question")
            let responses = try OpenAIResponses.request(endpoint:endpoint,key:"fixture",model:model,messages:history,tools:[],maxTokens:500,temperature:0.6,topP:0.3,reasoning:true,effort:level,company:"KIMI")
            let messages = try AnthropicMessages.request(endpoint:endpoint,key:"fixture",model:model,messages:history,tools:[],maxTokens:500,temperature:0.6,topP:0.3,thinking:true,effort:level,company:"KIMI")
            #expect(responses.url?.path == "/v1/responses" && messages.url?.path == "/anthropic/v1/messages")
            #expect(messages.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" && messages.value(forHTTPHeaderField: "x-api-key") == nil)
            for (request, field) in [(responses,"reasoning"),(messages,"output_config")] {
                let data = try #require(request.httpBody)
                let body = try #require(try JSONSerialization.jsonObject(with:data) as? [String:Any])
                #expect((body[field] as? [String:String])?["effort"] == expected)
                #expect(body["thinking"] == nil && body["include"] == nil && body["temperature"] == nil && body["top_p"] == nil)
            }
        }
    }
    for (model,toggle) in [("kimi-k2.6",true),("kimi-k2.7-code",false)] {
        var body: [String:Any] = [:]
        let p = ProviderProfile(company:"KIMI",model:model)
        try p.applyReasoningToggle(to:&body, ifThink:false, finalFormattedMessages:&history)
        p.applyReasoningLength(to:&body, thinkingLength:2)
        #expect((body["thinking"] as? [String:String])?["type"] == (toggle ? "disabled" : nil))
        #expect(body["reasoning_effort"] == nil)
    }
    var stream = ModelWireStream(format:.chat, captureReplay:true)
    _ = try stream.consume(["choices":[["delta":["reasoning_content":"part 1"]]]])
    _ = try stream.consume(["choices":[["delta":["reasoning_content":" + part 2","content":"answer"],"finish_reason":"stop"]]])
    let replay = try stream.replayMessages()
    #expect(replay.first?["reasoning_content"] as? String == "part 1 + part 2")
}
