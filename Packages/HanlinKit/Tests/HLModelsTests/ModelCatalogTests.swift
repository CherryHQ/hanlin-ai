import Foundation
import Testing
@testable import HLModels

@Test func bundledCatalogResolvesWithinProvider() throws {
    let catalog = try #require(ModelCatalog.bundled)
    #expect(catalog.entry(company: "openai", model: "o3")?.reasoning == true)
    #expect(catalog.entry(company: "unknown", model: "o3") == nil)
}

@Test func newerCatalogCannotOverrideCompatibleSnapshot() {
    #expect(throws: (any Error).self) {
        try ModelCatalog.decode(Data(#"{"minClientVersion":2,"providers":{"OPENAI":{}}}"#.utf8))
    }
}

private func snapshot(_ revision: Int, company: String = "CUSTOM", model: String = "demo", temperature: Bool = true) throws -> Data {
    let entry: [String: Any] = ["inputs": ["text"], "outputs": ["text"], "tools": false,
                                "reasoning": false, "reasoningOptions": false, "temperature": temperature]
    return try JSONSerialization.data(withJSONObject: ["revision": revision, "minClientVersion": 1,
                                                      "providers": [company: [model: entry]]])
}

@Test func updatesSurviveRelaunchAndRejectInvalidOrOlderSnapshots() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let bundled = try ModelCatalog.decode(snapshot(5, company: "OTHER"))
    let store = ModelCatalogStore(bundled: bundled, cache: file)
    let current = try snapshot(9, temperature: false)
    #expect(try store.install(current))
    #expect(try !store.install(snapshot(7)))
    #expect(throws: (any Error).self) { try store.install(Data("broken".utf8)) }
    let future = Data(#"{"revision":12,"minClientVersion":2,"providers":{}}"#.utf8)
    #expect(throws: (any Error).self) { try store.install(future) }
    #expect(try Data(contentsOf: file) == current)
    let restarted = ModelCatalogStore(bundled: bundled, cache: file)
    #expect(restarted.entry(company: "custom", model: "demo")?.temperature == false)
    #expect(restarted.entry(company: "other", model: "demo")?.temperature == true)
    let afterAppUpgrade = ModelCatalogStore(bundled: try ModelCatalog.decode(snapshot(10)), cache: file)
    #expect(afterAppUpgrade.entry(company: "custom", model: "demo")?.temperature == true)
}

@Test func failedDiskWriteDoesNotActivateNewMetadata() throws {
    let missingParent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let store = ModelCatalogStore(bundled: try ModelCatalog.decode(snapshot(1)), cache: missingParent.appendingPathComponent("catalog.json"))
    #expect(throws: (any Error).self) { try store.install(snapshot(2, temperature: false)) }
    #expect(store.entry(company: "CUSTOM", model: "demo")?.temperature == true)
}

@Test func correctedSamplingIsScopedToProviderOnEveryWireFormat() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ModelCatalogStore(bundled: nil, cache: file)
    _ = try store.install(snapshot(1, temperature: false))
    let endpoint = try #require(URL(string: "https://fixture.example/v1/chat/completions"))
    for company in ["CUSTOM", "OTHER"] {
        for format: ModelWireFormat in [.chat, .responses, .anthropic, .gemini] {
            let request = try ModelTextStream.request(format: format, endpoint: endpoint, key: "fixture", company: company,
                model: "demo", messages: [["role": "user", "content": "Hello"]], temperature: 0.75, catalog: store)
            let bytes = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            let config = body["generationConfig"] as? [String: Any] ?? body
            #expect((config["temperature"] != nil) == (company == "OTHER"))
        }
    }
}

@Test func correctedSpeechMetadataIsAvailableOffline() throws {
    let bundled = try #require(ModelCatalog.bundled)
    let speech = try #require(bundled.entry(company: "SILICONCLOUD", model: "FunAudioLLM/CosyVoice2-0.5B"))
    #expect(speech.outputs == ["audio"])
    #expect(speech.dedicatedSpeech == true)
}

private final class CatalogHTTPFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "catalog.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let data: Data
        let status: Int
        switch url.lastPathComponent {
        case "release": data = (try? snapshot(7, temperature: false)) ?? Data(); status = 200
        case "unpublished": data = Data(); status = 404
        case "interrupted":
            client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
            return
        default: data = Data("invalid".utf8); status = 200
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func httpRefreshActivatesValidReleaseAndPreservesItAcrossFailures() async throws {
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: cache) }
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [CatalogHTTPFixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let store = ModelCatalogStore(bundled: try ModelCatalog.decode(snapshot(6)), cache: cache)
    for path in ["release", "invalid", "unpublished", "interrupted"] {
        let source = try #require(URL(string: "https://catalog.test/" + path))
        await ModelCatalogUpdates(source: source, store: store, session: session).refreshIfNeeded()
        #expect(store.entry(company: "CUSTOM", model: "demo")?.temperature == false)
        let disk = try ModelCatalog.decode(Data(contentsOf: cache))
        #expect(disk.revision == 7)
    }
}
