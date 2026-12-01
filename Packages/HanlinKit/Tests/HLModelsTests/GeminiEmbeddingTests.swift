import Foundation
import Testing
import HLModels

private final class GeminiEmbeddingFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        var status = 200
        var json: [String: Any] = [:]
        if request.value(forHTTPHeaderField: "x-goog-api-key") != "fixture" || request.value(forHTTPHeaderField: "Authorization") != nil {
            status = 401
        } else if url.path == "/v1beta/models" {
            if url.query == nil {
                json = ["models": [["name":"models/chat", "supportedGenerationMethods":["generateContent"]],
                                   ["name":"models/single", "displayName":"Single", "supportedGenerationMethods":["embedContent"]]],
                        "nextPageToken":"page2"]
            } else if url.query == "pageToken=page2" {
                json = ["models": [["name":"models/single","supportedGenerationMethods":["embedContent"]],
                                   ["name":"models/batch","supportedGenerationMethods":["batchEmbedContents"]]]]
            } else { status = 400 }
        } else if request.httpMethod == "GET", url.lastPathComponent == "single" {
            json = ["supportedGenerationMethods":["embedContent"]]
        } else if request.httpMethod == "GET", url.lastPathComponent == "invalid" {
            json = ["supportedGenerationMethods":["batchEmbedContents"]]
        } else if request.httpMethod == "POST" {
            var bytes = request.httpBody ?? Data()
            if bytes.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true {
                    let n = stream.read(&buffer, maxLength: buffer.count)
                    if n <= 0 { break }
                    bytes.append(contentsOf: buffer.prefix(n))
                }
            }
            let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] ?? [:]
            let batch = url.path.hasSuffix(":batchEmbedContents")
            let inputs = batch ? object["requests"] as? [[String: Any]] ?? [] : [object]
            let model = url.lastPathComponent.components(separatedBy: ":")[0]
            let vectors = inputs.compactMap { input -> [String: [Int]]? in
                guard input["model"] as? String == "models/" + model,
                      let content = input["content"] as? [String: Any],
                      let parts = content["parts"] as? [[String: String]], let text = parts.first?["text"],
                      let value = Int(text) else { return nil }
                return ["values": [value, 1]]
            }
            if inputs.isEmpty || inputs.count > 100 || vectors.count != inputs.count { status = 400 }
            else if model == "invalid" { json = ["embeddings": [["values":[0, 0]]]] }
            else if model == "batch" && batch { json = ["embeddings": vectors] }
            else if model == "single" && url.path.hasSuffix(":embedContent") { json = ["embedding": vectors[0]] }
            else { status = 405 }
        } else { status = 404 }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Test func geminiEmbeddingsDiscoverEveryPageAndDispatchOnlyAdvertisedMethods() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [GeminiEmbeddingFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    #expect(throws: URLError.self) { try EmbeddingDirectory.gemini.request(key: nil) }
    let entries = try await EmbeddingDirectory.gemini.list(key: "fixture", session: session)
    #expect(entries.map(\.id) == ["single", "batch"])
    let texts = (1...105).map(String.init)
    let expected = (1...105).map { [Float($0), 1] }
    let batch = try await GeminiEmbeddingService.shared.vectors(texts: texts, model: "batch", key: "fixture", session: session)
    #expect(batch == expected)
    let restored = GeminiEmbeddingService()
    let single = try await restored.vectors(texts: ["2","1"], model: "single", key: "fixture", session: session)
    #expect(single == [[2,1],[1,1]])
    await #expect(throws: URLError.self) { try await restored.vectors(texts: ["1"], model: "invalid", key: "fixture", session: session) }
}

@Test func nativeModelMethodsDistinguishEmbeddingsFromGeneration() throws {
    let directory = try ProviderModelDirectory(company:"GOOGLE", format:.gemini, endpoint:EmbeddingDirectory.gemini.endpoint.absoluteString)
    let data = Data(#"{"models":[{"name":"models/e","supportedGenerationMethods":["embedContent","countTokens"]},{"name":"models/both","supportedGenerationMethods":["generateContent","embedContent"],"thinking":true,"inputTokenLimit":5000},{"name":"models/unknown"}]}"#.utf8)
    let rows = try directory.decode(data, page: directory.url).models
    #expect(rows.map(\.isEmbeddingOnly) == [true, false, false])
    #expect(rows[1].supportsEmbedding && rows[1].reasoning == true && rows[1].contextWindow == 5000)
}
