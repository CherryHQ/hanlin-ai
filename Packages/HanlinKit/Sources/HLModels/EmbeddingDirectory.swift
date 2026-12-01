import Foundation

public enum EmbeddingDirectory: String, CaseIterable, Sendable {
    case zhipu = "ZHIPUAI"
    case bailian = "QWEN"
    case qianfan = "WENXIN"
    case gemini = "GOOGLE"
    case openRouter = "OPENROUTER"
    case siliconFlow = "SILICONCLOUD"

    public struct Entry: Decodable, Sendable {
        public let id: String
        public let name: String?
        private let architecture: Architecture?
        private let output_modalities: [String]?
        fileprivate var declaresEmbeddings: Bool {
            (architecture?.output_modalities ?? output_modalities ?? []).contains { ["embedding", "embeddings"].contains($0.lowercased()) }
        }
        init(id: String, name: String?, inputs: [String]? = nil) {
            self.id = id
            self.name = name
            architecture = inputs.map { Architecture(input_modalities: $0) }
            output_modalities = nil
        }
        private struct Architecture: Decodable { var input_modalities: [String]?; var output_modalities: [String]? }
        public var acceptsText: Bool { architecture?.input_modalities?.contains("text") ?? true }
    }

    public var endpoint: URL {
        switch self {
        case .zhipu: URL(string: "https://open.bigmodel.cn/api/paas/v4/embeddings")!
        case .bailian: URL(string: "https://dashscope.aliyuncs.com/compatible-mode/v1/embeddings")!
        case .qianfan: URL(string: "https://qianfan.baidubce.com/v2/embeddings")!
        case .gemini: URL(string: "https://generativelanguage.googleapis.com/v1beta/models")!
        case .openRouter: URL(string: "https://openrouter.ai/api/v1/embeddings")!
        case .siliconFlow: URL(string: "https://api.siliconflow.cn/v1/embeddings")!
        }
    }

    public func request(key: String?) throws -> URLRequest {
        let url: URL
        switch self {
        case .gemini:
            guard let key, !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
            return try geminiDirectory().request(page: endpoint, key: key)
        case .qianfan, .bailian, .zhipu:
            guard key?.isEmpty == false else { throw URLError(.userAuthenticationRequired) }
            url = endpoint.deletingLastPathComponent().appending(component: "models")
        case .openRouter: url = endpoint.appending(component: "models")
        case .siliconFlow:
            guard key?.isEmpty == false else { throw URLError(.userAuthenticationRequired) }
            url = URL(string: "https://api.siliconflow.cn/v1/models?sub_type=embedding")!
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        if let key, !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        return request
    }

    public static func decode(_ data: Data) throws -> [Entry] {
        struct Page: Decodable { let data: [Entry] }
        let entries = try JSONDecoder().decode(Page.self, from: data).data
        guard entries.allSatisfy({ !$0.id.isEmpty }) else { throw URLError(.cannotParseResponse) }
        var ids: Set<String> = []
        return entries.filter { ids.insert($0.id).inserted }
    }

    private func geminiDirectory() throws -> ProviderModelDirectory {
        try ProviderModelDirectory(company: rawValue, format: .gemini, endpoint: endpoint.absoluteString)
    }

    public func list(key: String?, workspace: BailianWorkspace? = nil, session: URLSession = .shared) async throws -> [Entry] {
        if self == .bailian {
            guard let key, !key.isEmpty else { throw URLError(.userAuthenticationRequired) }
            if let workspace { return try await workspace.list(key: key, session: session) }
            let data = try await Self.fetch(request(key: key), session: session)
            return try Self.decode(data).filter {
                !$0.id.hasPrefix("text-embedding-async-") && ($0.declaresEmbeddings || BailianWorkspace.synchronousModels.contains($0.id))
            }
        }
        var page = try request(key: key)
        guard self == .gemini || self == .qianfan || self == .zhipu else { return try Self.decode(await Self.fetch(page, session: session)) }
        guard let key, let firstPage = page.url else { throw URLError(.badURL) }
        let directory = try ProviderModelDirectory(company: rawValue, format: self == .gemini ? .gemini : .compatible, endpoint: firstPage.absoluteString)
        var seenPages: Set<URL> = []
        var methods: [String: Set<String>] = [:]
        var entries: [Entry] = []
        while let url = page.url {
            try Task.checkCancellation()
            guard seenPages.insert(url).inserted else { throw ProviderModelDirectory.Failure.repeatedPage }
            let data = try await Self.fetch(page, session: session)
            let result = try directory.decode(data, page: url)
            for model in result.models where model.supportsEmbedding && methods[model.id] == nil {
                entries.append(Entry(id: model.id, name: model.name, inputs: model.inputs))
                methods[model.id] = Set(model.generationMethods ?? [])
            }
            guard let next = result.next else { break }
            page = try directory.request(page: next, key: key)
        }
        if self == .gemini { await GeminiEmbeddingService.shared.recordDirectory(methods, key: key) }
        return entries
    }

    static func fetch(_ request: URLRequest, session: URLSession) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else {
            throw NSError(domain: "EmbeddingDirectory", code: http.statusCode,
                          userInfo: [NSLocalizedDescriptionKey: "HTTP " + String(http.statusCode)])
        }
        return data
    }
}
