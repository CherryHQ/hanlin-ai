import CryptoKit
import Foundation

public actor GeminiEmbeddingService {
    public static let shared = GeminiEmbeddingService()
    private struct Model: Hashable {
        let keyHash: SHA256.Digest
        let id: String
        init(_ id: String, _ key: String) { self.id = id; keyHash = SHA256.hash(data: Data(key.utf8)) }
    }
    private var methods: [Model: Set<String>] = [:]

    public init() {}

    func recordDirectory(_ rows: [String: Set<String>], key: String) {
        let digest = SHA256.hash(data: Data(key.utf8))
        methods = methods.filter { $0.key.keyHash != digest }
        for (id, supported) in rows { methods[Model(id, key)] = supported }
    }

    public func vectors(texts: [String], model: String, key: String, session: URLSession = .shared) async throws -> [[Float]] {
        guard !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
        guard !model.isEmpty, !model.contains("/"), model != ".", model != "..", !texts.isEmpty else { throw URLError(.badURL) }
        let resource = EmbeddingDirectory.gemini.endpoint.appending(component: model)
        let identity = Model(model, key)
        let available: Set<String>
        if let cached = methods[identity] {
            available = cached
        } else {
            struct Info: Decodable { let supportedGenerationMethods: [String] }
            var request = URLRequest(url: resource)
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            let data = try await EmbeddingDirectory.fetch(request, session: session)
            available = Set(try JSONDecoder().decode(Info.self, from: data).supportedGenerationMethods)
            methods[identity] = available
        }
        let batch = available.contains("batchEmbedContents")
        guard batch || available.contains("embedContent") else { throw URLError(.unsupportedURL) }
        let method = batch ? "batchEmbedContents" : "embedContent"
        let url = EmbeddingDirectory.gemini.endpoint.appending(component: model + ":" + method)
        var values: [[Float]] = []
        struct Vector: Decodable { let values: [Float] }
        struct Single: Decodable { let embedding: Vector }
        struct Batch: Decodable { let embeddings: [Vector] }
        let batchSize = batch ? 100 : 1
        for start in stride(from: 0, to: texts.count, by: batchSize) {
            try Task.checkCancellation()
            let slice = texts[start..<min(texts.count, start + batchSize)]
            let inputs: [[String: Any]] = slice.map { ["model": "models/" + model, "content": ["parts": [["text": $0]]]] }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let body: [String: Any] = batch ? ["requests": inputs] : inputs[0]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data: Data
            do { data = try await EmbeddingDirectory.fetch(request, session: session) }
            catch { methods.removeValue(forKey: identity); throw error }
            let rows = batch ? try JSONDecoder().decode(Batch.self, from: data).embeddings :
                [try JSONDecoder().decode(Single.self, from: data).embedding]
            guard rows.count == inputs.count else { throw URLError(.cannotParseResponse) }
            for row in rows {
                guard row.values.count == (values.first?.count ?? row.values.count),
                      Embeddings.Query(row.values) != nil else { throw URLError(.cannotParseResponse) }
                values.append(row.values)
            }
        }
        return values
    }
}
