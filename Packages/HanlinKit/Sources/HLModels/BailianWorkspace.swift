import Foundation

/// The workspace and region are part of both the catalog address and the vector space.
public struct BailianWorkspace: Hashable, Sendable {
    public let host: String
    public init?(host: String) {
        let value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value != "dashscope-us.aliyuncs.com" {
            let labels = value.components(separatedBy: ".")
            let regions = ["cn-beijing", "ap-southeast-1", "cn-hongkong", "ap-northeast-1", "eu-central-1"]
            guard labels.count == 5, labels.suffix(3) == ["maas", "aliyuncs", "com"],
                  regions.contains(labels[1]), (1...63).contains(labels[0].utf8.count),
                  labels[0].first != "-", labels[0].last != "-",
                  labels[0].utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else { return nil }
        }
        self.host = value
    }

    public var endpoint: URL { URL(string: "https://" + host + "/compatible-mode/v1/embeddings")! }

    public func catalogRequest(page: Int, key: String) throws -> URLRequest {
        guard !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
        guard page > 0 else { throw URLError(.badURL) }
        var url = URLComponents()
        url.scheme = "https"
        url.host = host
        url.path = "/api/v1/models"
        url.queryItems = [URLQueryItem(name: "capabilities", value: "TR"), URLQueryItem(name: "page_no", value: String(page)),
                          URLQueryItem(name: "page_size", value: "100")]
        var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        return request
    }

    public func list(key: String, session: URLSession = .shared) async throws -> [EmbeddingDirectory.Entry] {
        struct Row: Decodable { let model: String; let name: String?; let capabilities: [String]? }
        struct Page: Decodable { let total: Int; let page_no: Int; let page_size: Int; let models: [Row] }
        struct Reply: Decodable { let success: Bool; let output: Page? }
        var result: [EmbeddingDirectory.Entry] = []
        var ids: Set<String> = []
        var page = 1
        while true {
            try Task.checkCancellation()
            let data = try await EmbeddingDirectory.fetch(catalogRequest(page: page, key: key), session: session)
            let reply = try JSONDecoder().decode(Reply.self, from: data)
            guard reply.success, let output = reply.output, output.page_no == page,
                  output.total >= 0, output.page_size > 0, !output.models.isEmpty || output.total == 0 else { throw URLError(.cannotParseResponse) }
            for row in output.models {
                guard !row.model.isEmpty else { throw URLError(.cannotParseResponse) }
                if row.capabilities?.contains("TR") != false, !row.model.hasPrefix("text-embedding-async-"),
                   ids.insert(row.model).inserted {
                    result.append(.init(id: row.model, name: row.name))
                }
            }
            if output.total == 0 || page > (output.total - 1) / output.page_size { return result }
            page += 1
        }
    }

    static let synchronousModels: Set<String> = ["qwen3.7-text-embedding", "qwen3.7-text-embedding-flash", "text-embedding-v4", "text-embedding-v3", "text-embedding-v2", "text-embedding-v1"]

    public static func batchSize(model: String) -> Int {
        switch model {
        case "qwen3.7-text-embedding": 20
        case "text-embedding-v4", "text-embedding-v3": 10
        case "text-embedding-v1", "text-embedding-v2": 25
        default: 1
        }
    }
}
