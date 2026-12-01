import Foundation
import Testing
import HLModels

private final class BailianFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var status = 200
        var body: [String: Any] = [:]
        let args = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let page = args.first { $0.name == "page_no" }?.value
        if request.value(forHTTPHeaderField: "Authorization") != "Bearer fixture" { status = 401 }
        else if url.host == "dashscope.aliyuncs.com", url.path == "/compatible-mode/v1/models" {
            body = ["data": [["id":"text-embedding-v4"], ["id":"future/compatible", "output_modalities":["embeddings"]], ["id":"text-embedding-async-v2"], ["id":"chat"]]]
        } else if url.host == "ws-sample.ap-southeast-1.maas.aliyuncs.com", url.path == "/api/v1/models",
                  args.contains(URLQueryItem(name:"capabilities",value:"TR")) {
            let rows: [[String: Any]]
            switch page {
            case "1": rows = [["model":"future/model", "capabilities":["TR"]], ["model":"text-embedding-async-v2"]]
            case "2": rows = [["model":"chat", "capabilities":["TG"]], ["model":"unknown", "name":"New model"]]
            default: rows = []; status = 400
            }
            body = ["success":true,"output":["page_no":Int(page ?? "") ?? 0, "total":4,"page_size":2,"models":rows]]
        } else { status = 404 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url:url,statusCode:status,httpVersion:nil,headerFields:nil)!, cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject:body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func bailianDirectoryKeepsWorkspaceScopeAndAllFilteredPages() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [BailianFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let ws = try #require(BailianWorkspace(host:" WS-SAMPLE.ap-southeast-1.maas.aliyuncs.com "))
    #expect(ws.endpoint.absoluteString == "https://ws-sample.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/embeddings")
    let rows = try await EmbeddingDirectory.bailian.list(key:"fixture",workspace:ws,session:session)
    #expect(rows.map(\.id) == ["future/model","unknown"] && rows.last?.name == "New model")
    let legacy = try await EmbeddingDirectory.bailian.list(key:"fixture",session:session)
    #expect(legacy.map(\.id) == ["text-embedding-v4", "future/compatible"])
    for host in ["a.cn-beijing.maas.aliyuncs.com.example", "a@b.cn-beijing.maas.aliyuncs.com", "w.bad.maas.aliyuncs.com", "-a.cn-beijing.maas.aliyuncs.com", ""] {
        #expect(BailianWorkspace(host:host) == nil)
    }
    #expect(BailianWorkspace(host:"dashscope-us.aliyuncs.com") != nil)
}

@Test func bailianSynchronousLimitsPreservePresetDimensions() throws {
    #expect(BailianWorkspace.batchSize(model:"qwen3.7-text-embedding") == 20)
    #expect(BailianWorkspace.batchSize(model:"text-embedding-v4") == 10)
    #expect(BailianWorkspace.batchSize(model:"text-embedding-v1") == 25)
    #expect(BailianWorkspace.batchSize(model:"future/model") == 1)
    let url = try #require(BailianWorkspace(host:"account.cn-beijing.maas.aliyuncs.com")?.endpoint)
    for dimension: Int? in [nil, 1024] {
        let request = try EmbeddingBatch.request(endpoint:url, key:"k", model:"text-embedding-v3", texts:["a","b"], dimensions:dimension)
        let data = try #require(request.httpBody)
        let body = try #require(try JSONSerialization.jsonObject(with:data) as? [String:Any])
        #expect(body["dimensions"] as? Int == dimension && body["model"] as? String == "text-embedding-v3")
    }
}
