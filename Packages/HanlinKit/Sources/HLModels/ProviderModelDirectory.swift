import Foundation

public struct DirectoryModel: Sendable {
    public let modelType: String?
    public let endpoints: [String]?
    public let generationMethods: [String]?
    public var supportsEmbedding: Bool {
        modelType == "embeddings" || outputs?.contains(where: { $0 == "embedding" || $0 == "embeddings" }) == true || endpoints?.contains("/v2/embeddings") == true ||
        generationMethods?.contains(where: { $0 == "embedContent" || $0 == "batchEmbedContents" }) == true
    }
    public var isEmbeddingOnly: Bool {
        guard supportsEmbedding else { return false }
        if let generationMethods { return !generationMethods.contains("generateContent") }
        return (modelType == nil || modelType == "embeddings") &&
            outputs?.contains(where: { $0 != "embedding" && $0 != "embeddings" }) != true &&
            endpoints?.contains(where: { ["/v2/chat/completions", "/v2/responses", "/anthropic/v1/messages"].contains($0) }) != true
    }
    public let id: String
    public let owner: String?
    public let name: String?
    public let contextWindow: Int?
    public let reportedEfforts: [String]?
    public let reportedMaxOutput: Int?
    public let maxOutput: Int?
    public let inputs: [String]?
    public let outputs: [String]?
    public let tools: Bool?
    public let reasoning: Bool?
    public let reasoningControl: Bool?
}

public struct ProviderModelDirectory {
    public enum Format { case compatible, anthropic, gemini }
    public enum Failure: Error { case invalidEndpoint, malformedPage, repeatedPage, unsafeNextPage }
    public let company: String
    public let format: Format
    public let url: URL

    public init(company: String, format: Format, endpoint: String) throws {
        self.company = company
        guard var parts = URLComponents(string: endpoint), let host = parts.host?.lowercased(),
              ["https","http"].contains(parts.scheme), parts.user == nil, parts.password == nil else {
            throw Failure.invalidEndpoint
        }
        let usesDeepSeekDirectory = company == "DEEPSEEK" && host == "api.deepseek.com"
        let usesQianfanDirectory = company == "WENXIN" && host == "qianfan.baidubce.com"
        let usesKimiDirectory = company == "KIMI" && host == "api.moonshot.cn"
        let usesStepDirectory = company == "STEP" && host == "api.stepfun.com"
        let usesMiMoDirectory = company == "MIMO" && host == "api.xiaomimimo.com"
        let usesOpenRouterDirectory = company == "OPENROUTER" && ["openrouter.ai", "eu.openrouter.ai"].contains(host)
        self.format = usesOpenRouterDirectory || usesMiMoDirectory || usesDeepSeekDirectory || usesQianfanDirectory || usesKimiDirectory || usesStepDirectory ? .compatible : format
        var path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let range = path.range(of: "/models/") { path = String(path[..<range.lowerBound]) }
        let suffixes = format == .gemini ? ["/openai/chat/completions", "/chat/completions", "/openai", "/models"] :
            ["/text/chatcompletion_v2", "/chat/completions", "/responses", "/messages", "/models"]
        if let suffix = suffixes.first(where: { ("/" + path).hasSuffix($0) }) {
            path = String(("/"+path).dropLast(suffix.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if path.isEmpty { path = format == .gemini ? "v1beta" : "v1" }
        parts.path = "/" + path + "/models"
        if usesOpenRouterDirectory {
            parts.path = "/api/v1/models/user"
            var query = parts.queryItems ?? []
            query.removeAll { ["output_modalities", "limit", "offset"].contains($0.name) }
            query.append(URLQueryItem(name: "output_modalities", value: "all"))
            parts.queryItems = query
        }
        if usesDeepSeekDirectory { parts.path = "/models" }
        if company == "MINIMAX", host == "api.minimax.cn", format == .anthropic { parts.path = "/anthropic/v1/models" }
        if usesKimiDirectory || usesMiMoDirectory { parts.path = "/v1/models" }
        if usesQianfanDirectory { parts.path = "/v2/models" }
        parts.queryItems = parts.queryItems?.filter { !["alt", "key"].contains($0.name) }
        guard let url = parts.url else { throw Failure.invalidEndpoint }
        self.url = url
    }

    public func request(page: URL, key: String) throws -> URLRequest {
        guard page.scheme == url.scheme, page.host == url.host, page.port == url.port, page.path == url.path,
              page.user == nil, page.password == nil else { throw Failure.unsafeNextPage }
        var request = URLRequest(url: page)
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch format {
        case .compatible: request.setValue("Bearer "+key, forHTTPHeaderField: "Authorization")
        case .anthropic:
            request.setValue(key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .gemini: request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        }
        return request
    }

    public func decode(_ data: Data, page: URL) throws -> (models: [DirectoryModel], next: URL?) {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = root[format == .gemini ? "models" : "data"] as? [[String: Any]] else { throw Failure.malformedPage }
        let qianfan = company == "WENXIN"
        let models = try rows.compactMap { row -> DirectoryModel? in
            if qianfan && row["status"] as? String == "offline" { return nil }
            guard var id = row[format == .gemini ? "name" : "id"] as? String, !id.isEmpty else { throw Failure.malformedPage }
            if ["KIMI":"api.moonshot.cn", "MINIMAX":"api.minimax.cn", "STEP":"api.stepfun.com", "MIMO":"api.xiaomimimo.com", "SILICONCLOUD":"api.siliconflow.cn"][company] == url.host?.lowercased(),
               RetiredModelIDs.contains(company: company, model: id) { return nil }
            if format == .gemini && id.hasPrefix("models/") { id.removeFirst(7) }
            let spec = ModelCatalogStore.shared.entry(company: company, model: id)
            let poeMetadata = company == "POE" ? row["metadata"] as? [String: Any] : nil
            let poeWindow = company == "POE" ? row["context_window"] as? [String: Any] : nil
            let nativeName = row["displayName"] as? String ?? row["display_name"] as? String
            let qianfanName = qianfan ? row["model_name"] as? String : nil
            let displayName = qianfanName ?? nativeName ?? poeMetadata?["display_name"] as? String ?? (format == .compatible ? row["name"] as? String : nil)
            let topProvider = row["top_provider"] as? [String: Any]
            let architecture = row["architecture"] as? [String: Any]
            let parameters = row["supported_parameters"] as? [String] ?? row["supported_features"] as? [String] ?? row["features"] as? [String]
            let reasoning = row["reasoning"] as? [String: Any]
            let deepSeekLevels = company == "DEEPSEEK" ? (row["effort"] as? [String: Any])?["supported_levels"] as? [String] : nil
            let deepSeekWindow = company == "DEEPSEEK" ? row["context_window"] as? Int : nil
            let output: Int?
            switch format {
            case .gemini: output = row["outputTokenLimit"] as? Int
            case .anthropic: output = row["max_tokens"] as? Int
            case .compatible:
                let nativeLimit = company == "DEEPSEEK" ? row["max_output_tokens"] as? Int : nil
                let qianfanLimit = qianfan ? row["max_tokens"] as? Int : nil
                output = qianfanLimit ?? nativeLimit ?? topProvider?["max_completion_tokens"] as? Int ?? poeWindow?["max_output_tokens"] as? Int
            }
            let reportedMaxOutput = output.flatMap { $0 > 0 ? $0 : nil }
            let poeEffort = (row["parameters"] as? [[String: Any]])?.first { $0["name"] as? String == "reasoning_effort" }
            let poeSchema = poeEffort?["schema"] as? [String: Any]
            let efforts = deepSeekLevels ?? reasoning?["supported_efforts"] as? [String] ?? poeSchema?["enum"] as? [String]
            let methods = format == .gemini ? row["supportedGenerationMethods"] as? [String] : nil
            let inputLimit = format == .gemini ? row["inputTokenLimit"] as? Int : nil
            let kimi = KimiModelRules(company: company, model: id)
            let thinking = format == .gemini ? row["thinking"] as? Bool : (company == "KIMI" ? row["supports_reasoning"] as? Bool : nil)
            var inputs = architecture?["input_modalities"] as? [String] ?? row["input_modalities"] as? [String]
            if company == "KIMI", row["supports_image_in"] is Bool || row["supports_video_in"] is Bool {
                var modalities = inputs ?? spec?.inputs ?? ["text"]
                for (field, modality) in [("supports_image_in", "image"), ("supports_video_in", "video")] {
                    if let supported = row[field] as? Bool {
                        modalities.removeAll { $0 == modality }
                        if supported { modalities.append(modality) }
                    }
                }
                inputs = modalities
            }
            let knownZhipuEmbedding = company == "ZHIPUAI" && ["embedding-2", "embedding-3"].contains(id)
            let outputModalities = architecture?["output_modalities"] as? [String] ?? row["output_modalities"] as? [String]
            return DirectoryModel(modelType: qianfan ? row["type"] as? String : nil,
                endpoints: qianfan ? row["endpoints"] as? [String] : nil, generationMethods: methods, id: id, owner: row["owned_by"] as? String,
                name: displayName ?? spec?.name,
                contextWindow: inputLimit ?? deepSeekWindow ?? row["context_length"] as? Int ?? poeWindow?["context_length"] as? Int ?? spec?.contextWindow,
                reportedEfforts: efforts,
                reportedMaxOutput: reportedMaxOutput, maxOutput: reportedMaxOutput ?? spec?.maxOutput,
                inputs: inputs,
                outputs: outputModalities ?? (knownZhipuEmbedding ? ["embedding"] : nil),
                tools: parameters.map { $0.contains("tools") || $0.contains("function_call") },
                reasoning: thinking ?? (deepSeekLevels?.isEmpty == false || reasoning != nil ? true : (parameters?.contains("reasoning") == true ? true : nil)),
                reasoningControl: kimi?.allowsThinkingToggle ?? deepSeekLevels.map { !$0.isEmpty } ?? reasoning?["supports_reasoning_effort"] as? Bool ??
                    ((reasoning?["supported_efforts"] as? [String]).map { !$0.isEmpty }) ??
                    (parameters?.contains("reasoning_effort") == true ? true : nil))
        }
        var cursor: (String, String)?
        if format == .gemini, let token = root["nextPageToken"] as? String, !token.isEmpty { cursor = ("pageToken", token) }
        if format == .anthropic, root["has_more"] as? Bool == true {
            guard let id = root["last_id"] as? String, !id.isEmpty else { throw Failure.malformedPage }
            cursor = ("after_id", id)
        }
        if let (field, value) = cursor {
            guard var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { throw Failure.invalidEndpoint }
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != field } + [URLQueryItem(name: field, value: value)]
            guard let next = parts.url else { throw Failure.invalidEndpoint }
            return (models, next)
        }
        if let href = (root["links"] as? [String: Any])?["next"] as? String, !href.isEmpty {
            guard let next = URL(string: href, relativeTo: page)?.absoluteURL else { throw Failure.malformedPage }
            _ = try request(page: next, key: "")
            return (models, next)
        }
        return (models, nil)
    }
}
