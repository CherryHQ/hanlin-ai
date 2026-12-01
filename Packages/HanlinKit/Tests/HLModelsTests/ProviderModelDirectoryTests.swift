import Foundation
import Testing
import HLModels

@Test func providerDirectoryPreservesPrefixesAndAccountScope() throws {
    for (company, endpoint, path) in [
        ("OPENROUTER","https://openrouter.ai/api/v1/chat/completions","/api/v1/models/user"),
        ("ZHIPUAI","https://open.bigmodel.cn/api/paas/v4/chat/completions","/api/paas/v4/models"),
        ("QWEN","https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions","/compatible-mode/v1/models"),
        ("MINIMAX","https://api.minimax.chat/v1/text/chatcompletion_v2","/v1/models"),
        ("DEEPSEEK","https://api.deepseek.com/v1/chat/completions","/models"),
        ("SILICONCLOUD","https://api.siliconflow.cn/v1/chat/completions","/v1/models")
    ] {
        let directory = try ProviderModelDirectory(company: company, format: .compatible, endpoint: endpoint)
        #expect(directory.url.path == path)
    }
}

@Test func paginationPreservesUnknownIDsAndRejectsCrossOriginLinks() throws {
    let directory = try ProviderModelDirectory(company: "OPENROUTER", format: .compatible, endpoint: "https://openrouter.ai/api/v1")
    let data = Data(#"{"data":[{"id":"vendor/new:extended","architecture":{"input_modalities":["image"],"output_modalities":["text"]},"supported_parameters":["tools"]}],"links":{"next":"?cursor=a"}}"#.utf8)
    let page = try directory.decode(data, page: directory.url)
    #expect(page.models.first?.id == "vendor/new:extended")
    #expect(page.models.first?.tools == true)
    #expect(page.next?.query == "cursor=a")
    let external = Data(#"{"data":[],"links":{"next":"https://other.example/api/v1/models/user"}}"#.utf8)
    #expect(throws: ProviderModelDirectory.Failure.self) { try directory.decode(external, page: directory.url) }
}

@Test func nativePaginationUsesProviderCursor() throws {
    let gemini = try ProviderModelDirectory(company: "GOOGLE", format: .gemini, endpoint: "https://example.org/v1beta/openai/chat/completions")
    let google = try gemini.decode(Data(#"{"models":[{"name":"models/example"}],"nextPageToken":"second"}"#.utf8), page: gemini.url)
    #expect(google.models.first?.id == "example")
    #expect(google.next?.query == "pageToken=second")
    let anthropic = try ProviderModelDirectory(company: "ANTHROPIC", format: .anthropic, endpoint: "https://example.org/v1/messages")
    let result = try anthropic.decode(Data(#"{"data":[{"id":"hello"}],"has_more":true,"last_id":"hello"}"#.utf8), page: anthropic.url)
    #expect(result.next?.query == "after_id=hello")
}

@Test func openRouterAccountDirectoryRequestsAllModalitiesForBothRegions() throws {
    for host in ["openrouter.ai", "eu.openrouter.ai"] {
        let directory = try ProviderModelDirectory(company: "OPENROUTER", format: .anthropic,
            endpoint: "https://\(host)/api/v1/messages?limit=2&offset=3&output_modalities=text")
        let request = try directory.request(page: directory.url, key: "fixture")
        #expect(request.url?.absoluteString == "https://\(host)/api/v1/models/user?output_modalities=all")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
        let payload = Data(#"{"data":[{"id":"listed","expiration_date":"2020-01-01","architecture":{"output_modalities":["embeddings"]}}]}"#.utf8)
        #expect(try directory.decode(payload, page: directory.url).models.first?.isEmbeddingOnly == true)
    }
}

@Test func siliconCloudRetirementsPreserveOtherDeploymentsAndScheduledModels() throws {
    let ids = ["Pro/zai-org/GLM-5.1", "zai-org/GLM-5.1", "XingChenAGI/Xing4.0-29B", "MiniMaxAI/MiniMax-H3"]
    let data = try JSONSerialization.data(withJSONObject: ["data": ids.map { ["id": $0] }])
    for (company, host, expected) in [("SILICONCLOUD", "api.siliconflow.cn", Array(ids.dropFirst())),
                                       ("CUSTOM", "example.org", ids)] {
        let directory = try ProviderModelDirectory(company: company, format: .compatible, endpoint: "https://\(host)/v1")
        #expect(try directory.decode(data, page: directory.url).models.map(\.id) == expected)
    }
}
