import Foundation
import Testing
import HLModels

private final class QianfanFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var json: [String: Any] = [:]
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer test" { status = 401 }
        else if url.path == "/v2/models" {
            json = ["data": [
                ["id":"chat", "type":"chat", "status":"new"],
                ["id":"future", "model_name":"New Vector", "type":"embeddings", "status":"soon_offline"],
                ["id":"retired", "type":"embeddings", "status":"offline"],
                ["id":"image", "architecture":["input_modalities":["image"], "output_modalities":["embedding"]]],
                ["id":"custom/one", "endpoints":["/v2/embeddings"]],
                ["id":"rank", "type":"rerank"]]]
        } else if url.path == "/v2/embeddings" {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    data.append(contentsOf: buffer.prefix(n))
                }
            }
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let model = body?["model"] as? String
            let texts = body?["input"] as? [String] ?? []
            if texts.isEmpty || texts.count > (model == "tao-8k" ? 1 : 16) || body?["dimensions"] != nil { status = 400 }
            else {
                json["data"] = texts.enumerated().reversed().map { ["index": $0.offset, "embedding": [Int($0.element)!, 1]] as [String: Any] }
            }
        } else { status = 404 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion:nil, headerFields:nil)!, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func qianfanDirectoryAndBatchLimitsFollowServiceMetadata() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [QianfanFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let entries = try await EmbeddingDirectory.qianfan.list(key: "test", session: session)
    #expect(entries.map(\.id) == ["future", "image", "custom/one"])
    #expect(entries.filter(\.acceptsText).map(\.id) == ["future", "custom/one"])
    #expect(entries.first?.name == "New Vector")
    for model in ["tao-8k","custom/one"] {
        let vectors = try await EmbeddingBatch.qianfanVectors(texts: (1...19).map(String.init), model:model, key:"test", session:session)
        #expect(vectors == (1...19).map { [Float($0), 1] })
    }
}

@Test func qianfanAnthropicUsesNativeMessagesButCompatibleDirectory() throws {
    let endpoint = URL(string:"https://qianfan.baidubce.com/v2/chat/completions")!
    let directory = try ProviderModelDirectory(company:"WENXIN", format:.anthropic, endpoint:endpoint.absoluteString)
    #expect(directory.url.path == "/v2/models")
    #expect(try directory.request(page:directory.url, key:"fixture").value(forHTTPHeaderField:"Authorization") == "Bearer fixture")
    let json = #"{"data":[{"id":"a","model_name":"Display","max_tokens":4096,"max_completions_tokens":8192,"endpoints":["/anthropic/v1/messages"],"features":["function_call"]},{"id":"old","status":"offline"},{"id":"unknown"}]}"#
    let rows = try directory.decode(Data(json.utf8), page: directory.url).models
    #expect(rows.map(\.id) == ["a","unknown"] && rows[0].reportedMaxOutput == 4096 && rows[0].tools == true)
    let request = try AnthropicMessages.request(endpoint:endpoint,key:"fixture",model:"a",messages:[["role":"user","content":"test"]],tools:[],maxTokens:128,temperature:0,topP:0,thinking:false,effort:0,company:"WENXIN")
    #expect(request.url?.path == "/anthropic/v1/messages")
    #expect(request.value(forHTTPHeaderField:"x-api-key") == "fixture")
}
