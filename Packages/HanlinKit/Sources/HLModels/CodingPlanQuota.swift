import Foundation

/// Fetches and parses remaining quota for MiniMax M Plan (`/v1/token_plan/remains`).
public enum MiniMaxPlanQuota {
    public struct ModelRemain: Equatable, Sendable {
        public let modelName: String
        public let totalCount: Int
        public let remainingCount: Int
        public let remainsTimeMs: Int64?

        public init(modelName: String, totalCount: Int, remainingCount: Int, remainsTimeMs: Int64? = nil) {
            self.modelName = modelName
            self.totalCount = totalCount
            self.remainingCount = remainingCount
            self.remainsTimeMs = remainsTimeMs
        }
    }

    public enum Failure: LocalizedError, Equatable {
        case invalidEndpoint
        case httpError(Int)
        case apiError(Int, String)
        case emptyResponse

        public var errorDescription: String? {
            switch self {
            case .invalidEndpoint: "Invalid MiniMax M Plan endpoint."
            case .httpError(let code): "MiniMax quota HTTP error \(code)."
            case .apiError(let code, let msg): "MiniMax quota error \(code): \(msg)"
            case .emptyResponse: "No remaining quota records returned."
            }
        }
    }

    private struct ResponseBody: Decodable {
        struct BaseResp: Decodable {
            let status_code: Int?
            let status_msg: String?
        }
        struct RawItem: Decodable {
            let model_name: String?
            let current_interval_total_count: Int?
            let current_interval_usage_count: Int?
            let current_interval_remaining_count: Int?
            let remains_time: Int64?
        }
        let base_resp: BaseResp?
        let model_remains: [RawItem]?
    }

    public static func endpoint(from configuredURL: URL?) -> URL? {
        guard let configuredURL,
              let scheme = configuredURL.scheme, ["https", "http"].contains(scheme.lowercased()),
              let host = configuredURL.host, !host.isEmpty else {
            return URL(string: "https://api.minimax.cn/v1/token_plan/remains")
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = configuredURL.port
        components.path = "/v1/token_plan/remains"
        return components.url
    }

    public static func parse(_ data: Data) throws -> [ModelRemain] {
        let decoded = try JSONDecoder().decode(ResponseBody.self, from: data)
        if let code = decoded.base_resp?.status_code, code != 0 {
            throw Failure.apiError(code, decoded.base_resp?.status_msg ?? "Unknown error")
        }
        guard let items = decoded.model_remains, !items.isEmpty else {
            throw Failure.emptyResponse
        }
        return items.compactMap { item in
            guard let name = item.model_name, !name.isEmpty else { return nil }
            let total = item.current_interval_total_count ?? 0
            let remaining: Int
            if let explicit = item.current_interval_remaining_count {
                remaining = max(0, explicit)
            } else if let used = item.current_interval_usage_count {
                remaining = max(0, total - used)
            } else {
                remaining = total
            }
            return ModelRemain(
                modelName: name,
                totalCount: total,
                remainingCount: remaining,
                remainsTimeMs: item.remains_time
            )
        }
    }

    public static func fetch(
        token: String,
        configuredURL: URL? = nil,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) async throws -> [ModelRemain] {
        guard let url = endpoint(from: configuredURL) else { throw Failure.invalidEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.httpError(0) }
        guard (200...299).contains(http.statusCode) else { throw Failure.httpError(http.statusCode) }
        return try parse(data)
    }

    public static func formatSummary(_ remains: [ModelRemain]) -> String {
        remains.map { "\($0.modelName): \($0.remainingCount)/\($0.totalCount)" }.joined(separator: " · ")
    }
}
