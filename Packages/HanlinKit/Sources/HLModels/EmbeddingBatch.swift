import Foundation

public enum EmbeddingBatch {
    public static func request(endpoint: URL, key: String, model: String, texts: [String], dimensions: Int?, includeEncodingFormat: Bool = true) throws -> URLRequest {
        var body: [String: Any] = ["model": model, "input": texts]
        if includeEncodingFormat { body["encoding_format"] = "float" }
        if let dimensions { body["dimensions"] = dimensions }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public static func qianfanVectors(texts: [String], model: String, key: String, session: URLSession = .shared) async throws -> [[Float]] {
        let limit = model.lowercased() == "tao-8k" ? 1 : 16
        return try await vectors(texts: texts, model: model, key: key, endpoint: EmbeddingDirectory.qianfan.endpoint,
                                 dimensions: nil, limit: limit, session: session)
    }

    public static func bailianVectors(texts: [String], model: String, key: String, workspace: BailianWorkspace?, dimensions: Int?, session: URLSession = .shared) async throws -> [[Float]] {
        try await vectors(texts: texts, model: model, key: key, endpoint: workspace?.endpoint ?? EmbeddingDirectory.bailian.endpoint,
                          dimensions: dimensions, limit: BailianWorkspace.batchSize(model: model), session: session)
    }

    public static func zhipuVectors(texts: [String], model: String, key: String, dimensions: Int?, session: URLSession = .shared) async throws -> [[Float]] {
        // For embedding-2, 16 individually valid 512-token texts fit the 8K request budget.
        let limit: Int
        switch model {
        case "embedding-2": limit = 16
        case "embedding-3": limit = 64
        default: limit = 1
        }
        let requestedDimension = model == "embedding-2" ? nil : dimensions
        if model == "embedding-3", let requestedDimension, ![256, 512, 1024, 2048].contains(requestedDimension) {
            throw URLError(.badURL)
        }
        return try await vectors(texts: texts, model: model, key: key, endpoint: EmbeddingDirectory.zhipu.endpoint,
                                 dimensions: requestedDimension, limit: limit, includeEncodingFormat: false, session: session)
    }

    private static func vectors(texts: [String], model: String, key: String, endpoint: URL, dimensions: Int?, limit: Int, includeEncodingFormat: Bool = true, session: URLSession) async throws -> [[Float]] {
        guard !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
        guard !texts.isEmpty, !texts.contains(where: \.isEmpty) else { throw URLError(.zeroByteResource) }
        var vectors: [[Float]] = []
        for start in stride(from: 0, to: texts.count, by: limit) {
            try Task.checkCancellation()
            let inputs = Array(texts[start..<min(start + limit, texts.count)])
            let request = try Self.request(endpoint: endpoint, key: key, model: model, texts: inputs, dimensions: dimensions, includeEncodingFormat: includeEncodingFormat)
            let data = try await EmbeddingDirectory.fetch(request, session: session)
            let batch = try decode(data, count: inputs.count)
            if let first = vectors.first, batch.first?.count != first.count { throw URLError(.cannotParseResponse) }
            vectors.append(contentsOf: batch)
        }
        return vectors
    }

    private struct Reply: Decodable {
        struct Row: Decodable {
            let index: Int?
            let embedding: [Float]
        }
        let data: [Row]
    }

    /// Some compatible services omit all indices. Indexed responses must form a complete permutation.
    public static func decode(_ data: Data, count: Int) throws -> [[Float]] {
        let rows = try JSONDecoder().decode(Reply.self, from: data).data
        guard rows.count == count, let dimension = rows.first?.embedding.count, dimension > 0 else {
            throw URLError(.cannotParseResponse)
        }
        let indexed = rows[0].index != nil
        var ordered = [[Float]](repeating: [], count: count)
        for (position, row) in rows.enumerated() {
            let index = row.index ?? position
            guard indexed == (row.index != nil), ordered.indices.contains(index), ordered[index].isEmpty,
                  row.embedding.count == dimension, Embeddings.Query(row.embedding) != nil else { throw URLError(.cannotParseResponse) }
            ordered[index] = row.embedding
        }
        return ordered
    }
}
