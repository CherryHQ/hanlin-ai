import Foundation
import Testing
import HLModels

private final class ZhipuFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        do {
            guard let url = request.url, url.host == "open.bigmodel.cn",
                  request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture" else { throw URLError(.badURL) }
            let reply: Data
            switch url.path {
            case "/api/paas/v4/models":
                reply = Data(#"{"data":[{"id":"glm-4.6v"},{"id":"embedding-3"},{"id":"embedding-2"},{"id":"unknown"},{"id":"future-vector","architecture":{"output_modalities":["embeddings"],"input_modalities":["text"]}}]}"#.utf8)
            case "/api/paas/v4/embeddings":
                let body = try payload()
                guard let model = body["model"] as? String, let texts = body["input"] as? [String],
                      !texts.isEmpty, body["encoding_format"] == nil else { throw URLError(.badServerResponse) }
                let size = model == "embedding-3" ? 64 : 16
                guard texts.count <= size, body["dimensions"] as? Int == (model == "embedding-3" ? 1024 : nil) else {
                    throw URLError(.badServerResponse)
                }
                let rows: [[String: Any]] = try texts.enumerated().reversed().map { i, text in
                    guard let n = Int(text) else { throw URLError(.badURL) }
                    return ["index":i, "embedding":[n,1]]
                }
                reply = try JSONSerialization.data(withJSONObject:["data":rows])
            default: throw URLError(.badURL)
            }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url:url,statusCode:200,httpVersion:nil,headerFields:nil)!, cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self, didLoad: reply)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError:error) }
    }

    private func payload() throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating:0,count:4096)
            while true {
                let size = stream.read(&bytes,maxLength:bytes.count)
                if size <= 0 { break }
                data.append(contentsOf:bytes.prefix(size))
            }
        }
        guard let body = try JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw URLError(.cannotParseResponse) }
        return body
    }
    override func stopLoading() {}
}

@Test func zhipuVectorCatalogUsesAccountIDsAndDeclaredModalities() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ZhipuFixture.self]
    let session = URLSession(configuration:config)
    defer { session.invalidateAndCancel() }
    let list = try await EmbeddingDirectory.zhipu.list(key:"fixture",session:session)
    #expect(list.map(\.id) == ["embedding-3","embedding-2","future-vector"])
    for id in ["embedding-2","embedding-3"] {
        let vectors = try await EmbeddingBatch.zhipuVectors(texts:(1...65).map(String.init),model:id,key:"fixture",dimensions:1024,session:session)
        #expect(vectors == (1...65).map { [Float($0),1] })
    }
    await #expect(throws: URLError.self) {
        try await EmbeddingBatch.zhipuVectors(texts:["1"],model:"embedding-3",key:"fixture",dimensions:123,session:session)
    }
    #expect(throws: URLError.self) { try EmbeddingDirectory.zhipu.request(key:nil) }
}

@Test func mandatoryGLMThinkingDoesNotMutateUserTextOrSendDisable() throws {
    for id in ["glm-5.3","glm-5.3-flash","glm-4.7"] {
        var body: [String:Any] = [:]
        var history: [[String:Any]] = [["role":"user","content":"fixture"]]
        let profile = ProviderProfile(company:"ZHIPUAI",model:id)
        try profile.applyReasoningToggle(to:&body, ifThink:false, finalFormattedMessages:&history)
        #expect((body["thinking"] as? [String:String])?["type"] == (id == "glm-4.7" ? "disabled" : nil))
        #expect(history.first?["content"] as? String == "fixture")
    }
    #expect(!ProviderProfile.requiresThinking(company:"CUSTOM",model:"glm-5.3"))
}
