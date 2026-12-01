import Foundation
import Testing
import HLModels

@Test func aggregationServicesUseTheirEmbeddingDirectories() throws {
    let router = try EmbeddingDirectory.openRouter.request(key: nil)
    #expect(router.url?.absoluteString == "https://openrouter.ai/api/v1/embeddings/models")
    #expect(router.value(forHTTPHeaderField: "Authorization") == nil)
    let silicon = try EmbeddingDirectory.siliconFlow.request(key: "fixture")
    #expect(silicon.url?.absoluteString == "https://api.siliconflow.cn/v1/models?sub_type=embedding")
    #expect(silicon.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
    #expect(throws: URLError.self) { try EmbeddingDirectory.siliconFlow.request(key: "") }
    let entries = try EmbeddingDirectory.decode(Data(#"{"data":[{"id":"Pro/org/a"},{"id":"unknown/new","architecture":{"input_modalities":["text","image"]}},{"id":"Pro/org/a"},{"id":"vision","architecture":{"input_modalities":["image"]}}]}"#.utf8))
    #expect(entries.map(\.id) == ["Pro/org/a", "unknown/new", "vision"])
    #expect(entries.filter(\.acceptsText).map(\.id) == ["Pro/org/a", "unknown/new"])
}

@Test func embeddingDiscoveryPreservesRemoteIDAndUsesNativeDimensions() throws {
    for provider in [EmbeddingDirectory.siliconFlow, .openRouter] {
        for dimensions: Int? in [nil, 1024] {
            let request = try EmbeddingBatch.request(endpoint: provider.endpoint, key: "fixture", model: "Pro/org/a", texts: ["first", "second"], dimensions: dimensions)
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(request.httpMethod == "POST" && request.url?.path.hasSuffix("/embeddings") == true)
            #expect(body["model"] as? String == "Pro/org/a" && body["input"] as? [String] == ["first","second"])
            #expect(body["dimensions"] as? Int == dimensions)
        }
    }
}
