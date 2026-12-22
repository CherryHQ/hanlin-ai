//
//  AIMLAPIToolbox.swift
//  AI_HLY
//
//  AI/ML API (https://aimlapi.com) helpers: Toolbox web search and model list filtering.
//  AI/ML API 辅助方法：Toolbox 网页搜索与模型列表过滤。
//

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum AIMLAPIToolbox {
    /// Toolbox 主机，密钥只允许发往该主机 / The only host that receives the API key
    static let toolboxHost = "tools.aimlapi.com"
    /// 运行工具的接口 / Tool run endpoint
    static let runURL = "https://tools.aimlapi.com/v1/tools/run"
    /// 网页搜索工具 ID / Web search tool id
    static let webSearchTool = "web/search"
    /// Toolbox web/search 单次最多返回 20 条 / web/search returns at most 20 results
    static let maxResults = 20

    /// 单条搜索结果 / One search result
    struct SearchItem: Equatable {
        let title: String
        let url: String
        let snippet: String
    }

    enum ToolboxError: LocalizedError {
        case untrustedURL
        case httpError(Int)
        case toolError(String)

        var errorDescription: String? {
            switch self {
            case .untrustedURL:
                return "AI/ML API 搜索地址必须是 https://\(AIMLAPIToolbox.toolboxHost)"
            case .httpError(let code):
                return "AI/ML API 搜索请求失败，状态码: \(code)"
            case .toolError(let message):
                return "AI/ML API 搜索失败: \(message)"
            }
        }
    }

    // MARK: 主机校验 / Host check

    /// 仅 https://tools.aimlapi.com（默认端口、无 userinfo）视为可信
    static func isTrustedToolboxURL(_ url: URL?) -> Bool {
        guard let url = url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == toolboxHost,
              url.user == nil, url.password == nil else {
            return false
        }
        if let port = url.port, port != 443 {
            return false
        }
        return true
    }

    /// 重定向策略：只跟随到可信主机的跳转，否则停止，避免 Authorization 被带到其他主机
    static func allowedRedirect(_ request: URLRequest) -> URLRequest? {
        return isTrustedToolboxURL(request.url) ? request : nil
    }

    final class RedirectGuard: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(AIMLAPIToolbox.allowedRedirect(request))
        }
    }

    // MARK: 网页搜索 / Web search

    static func makeSearchRequest(query: String, apiKey: String, requestURL: String, searchCount: Int) throws -> URLRequest {
        guard let url = URL(string: requestURL), isTrustedToolboxURL(url) else {
            throw ToolboxError.untrustedURL
        }
        let body: [String: Any] = [
            "tool": webSearchTool,
            "input": [
                "query": query,
                "max_results": min(max(searchCount, 1), maxResults)
            ]
        ]
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 120
        return request
    }

    /// 解析 /v1/tools/run 返回 / Parse a /v1/tools/run response
    static func parseSearchResponse(_ data: Data) throws -> [SearchItem] {
        struct RunResponse: Decodable {
            struct Output: Decodable {
                let results: [Result]?
            }
            struct Result: Decodable {
                let url: String?
                let title: String?
                let snippet: String?
            }
            struct ErrorBody: Decodable {
                let message: String?
            }
            let status: String?
            let is_error: Bool?
            let output: Output?
            let error: ErrorBody?
        }

        let run = try JSONDecoder().decode(RunResponse.self, from: data)
        if run.is_error == true || run.error != nil {
            throw ToolboxError.toolError(run.error?.message ?? run.status ?? "unknown")
        }
        return (run.output?.results ?? []).compactMap { item in
            guard let url = item.url, !url.isEmpty else { return nil }
            return SearchItem(title: item.title ?? url, url: url, snippet: item.snippet ?? "")
        }
    }

    static func search(query: String, apiKey: String, requestURL: String, searchCount: Int) async throws -> [SearchItem] {
        let request = try makeSearchRequest(query: query, apiKey: apiKey, requestURL: requestURL, searchCount: searchCount)
        let session = URLSession(configuration: .ephemeral, delegate: RedirectGuard(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200...299).contains(statusCode) else {
            throw ToolboxError.httpError(statusCode)
        }
        return try parseSearchResponse(data)
    }

    // MARK: 模型列表 / Model list

    /// /v1/models 中同一模型可能按接口类型出现多次，这里只保留 openai/chat-completions
    static func chatModelIDs(fromModelsResponse data: Data) -> Set<String>? {
        struct ModelsResponse: Decodable {
            struct Model: Decodable {
                let id: String
                let type: String?
            }
            let data: [Model]
        }
        guard let response = try? JSONDecoder().decode(ModelsResponse.self, from: data),
              response.data.contains(where: { $0.type != nil }) else {
            return nil
        }
        return Set(response.data.filter { $0.type == "openai/chat-completions" }.map { $0.id })
    }
}
