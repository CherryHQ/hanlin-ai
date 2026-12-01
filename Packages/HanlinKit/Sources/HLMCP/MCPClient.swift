import Foundation
import HLFoundation
import HLRuntime

/// An initialized Streamable HTTP session. Reconnecting creates a new client;
/// a failed tool call is never automatically repeated.
public struct MCPClient: Sendable {
    public enum Failure: LocalizedError, Equatable {
        case invalidEndpoint, invalidResponse, unsupportedVersion, toolsUnavailable, repeatedCursor, expiredSession, changedCatalog
        case http(Int), rpc(Int, String), unavailable(String)

        public var errorDescription: String? {
            switch self {
            case .expiredSession: "MCP session expired. Rediscover tools before a new call."
            case .changedCatalog: "MCP tool catalog changed. Rediscover tools before a new call."
            case .invalidEndpoint: "Invalid MCP endpoint."
            case .invalidResponse: "Invalid or incomplete MCP response."
            case .unsupportedVersion: "The server selected an unsupported MCP protocol version."
            case .toolsUnavailable: "The server did not advertise tools."
            case .repeatedCursor: "The server repeated a catalog cursor."
            case .unavailable(let feature): "The server did not advertise \(feature)."
            case .http(let status): "MCP HTTP error \(status)."
            case .rpc(let code, let message): "MCP error \(code): \(message)"
            }
        }
    }

    public struct Tool: Decodable, Sendable {
        public let name: String
        public let description: String?
        public let inputSchema: [String: JSONValue]
    }

    public struct ToolOutput: Sendable {
        public let preview: String
        public let isError: Bool
        public let file: String?
        /// Only temporary sessions retain oversized originals in memory.
        public let temporaryOriginal: String?
    }

    public struct Resource: Decodable, Sendable {
        public let uri: String
        public let name: String
        public let title: String?
        public let mimeType: String?
    }

    public struct ResourceContent: Decodable, Sendable {
        public let uri: String
        public let mimeType: String?
        public let text: String?
        public let blob: Data?
    }

    public struct Prompt: Decodable, Sendable {
        public struct Argument: Decodable, Sendable {
            public let name: String
            public let description: String?
            public let required: Bool?
        }
        public let name: String
        public let title: String?
        public let description: String?
        public let arguments: [Argument]?
    }

    public struct PromptMessage: Decodable, Sendable {
        public let role: String
        public let content: [String: JSONValue]
    }

    private struct ToolPage: Decodable { let tools: [Tool]; let nextCursor: String? }
    private struct ResourcePage: Decodable { let resources: [Resource]; let nextCursor: String? }
    private struct PromptPage: Decodable { let prompts: [Prompt]; let nextCursor: String? }
    private struct ReadResult: Decodable { let contents: [ResourceContent] }
    private struct PromptResult: Decodable { let messages: [PromptMessage] }
    private struct RPCError: Decodable { let code: Int; let message: String }
    private struct Reply<T: Decodable>: Decodable {
        let jsonrpc: String
        let id: String?
        let method: String?
        let result: T?
        let error: RPCError?
    }
    private struct Handshake: Decodable {
        let protocolVersion: String
        let capabilities: [String: JSONValue]
    }

    private let endpoint: URL
    private let bearer: String?
    private let session: URLSession
    private final class SessionState: @unchecked Sendable {
        private let lock = NSLock()
        private var revision = UUID()
        private var expired = false

        var catalogRevision: UUID { lock.withLock { revision } }
        var isExpired: Bool { lock.withLock { expired } }
        func invalidateCatalog() { lock.withLock { revision = UUID() } }
        func expire() { lock.withLock { expired = true } }
    }
    private let state = SessionState()
    var catalogRevision: UUID { state.catalogRevision }
    var isExpired: Bool { state.isExpired }

    private var sessionID: String?
    private var version: String?
    public private(set) var capabilities: [String: JSONValue] = [:]

    public static func accepts(_ endpoint: URL) -> Bool {
        guard let host = endpoint.host, !host.isEmpty, endpoint.user == nil, endpoint.password == nil,
              endpoint.fragment == nil else { return false }
        return endpoint.scheme == "https" || (endpoint.scheme == "http" && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host))
    }

    public static func connect(endpoint: URL, bearer: String? = nil, session: URLSession = URLSession(configuration: .ephemeral)) async throws -> Self {
        guard accepts(endpoint) else { throw Failure.invalidEndpoint }
        var client = Self(endpoint: endpoint, bearer: bearer, session: session)
        let latest = "2025-11-25"
        let params: [String: JSONValue] = [
            "protocolVersion": .string(latest), "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("Hanlin"), "version": .string("2.0")])
        ]
        let (hello, headers): (Handshake, HTTPURLResponse) = try await client.rpc("initialize", params)
        guard [latest, "2025-06-18", "2025-03-26"].contains(hello.protocolVersion) else { throw Failure.unsupportedVersion }
        client.version = hello.protocolVersion
        client.capabilities = hello.capabilities
        client.sessionID = headers.value(forHTTPHeaderField: "Mcp-Session-Id")
        let request = try client.request("notifications/initialized", nil, id: nil)
        let (_, response) = try await session.data(for: request, delegate: RedirectPolicy())
        guard let response = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        guard response.statusCode == 202 else { throw Failure.http(response.statusCode) }
        return client
    }

    public func listTools() async throws -> [Tool] {
        try await list("tools", items: \ToolPage.tools, next: \.nextCursor)
    }

    public func listResources() async throws -> [Resource] {
        try await list("resources", items: \ResourcePage.resources, next: \.nextCursor)
    }

    public func listPrompts() async throws -> [Prompt] {
        try await list("prompts", items: \PromptPage.prompts, next: \.nextCursor)
    }

    private func list<Page: Decodable, Item>(_ feature: String, items: KeyPath<Page, [Item]>,
                                             next: KeyPath<Page, String?>) async throws -> [Item] {
        guard capabilities[feature] != nil else { return [] }
        var result: [Item] = []
        var cursor: String?
        var seen = Set<String>()
        repeat {
            let (page, _): (Page, HTTPURLResponse) = try await rpc(feature + "/list", cursor.map { ["cursor": .string($0)] })
            result += page[keyPath: items]
            cursor = page[keyPath: next]
            if let cursor, !seen.insert(cursor).inserted { throw Failure.repeatedCursor }
        } while cursor != nil
        return result
    }

    public func readResource(uri: String) async throws -> [ResourceContent] {
        guard capabilities["resources"] != nil else { throw Failure.unavailable("resources") }
        let (reply, _): (ReadResult, HTTPURLResponse) = try await rpc("resources/read", ["uri": .string(uri)])
        guard reply.contents.allSatisfy({ ($0.text == nil) != ($0.blob == nil) }) else { throw Failure.invalidResponse }
        return reply.contents
    }

    public func getPrompt(name: String, arguments: [String: String]) async throws -> [PromptMessage] {
        guard capabilities["prompts"] != nil else { throw Failure.unavailable("prompts") }
        let (reply, _): (PromptResult, HTTPURLResponse) = try await rpc("prompts/get", [
            "name": .string(name), "arguments": .object(arguments.mapValues(JSONValue.string))
        ])
        return reply.messages
    }

    public func callTool(_ name: String, arguments: [String: JSONValue], workspace: RunWorkspace?) async throws -> ToolOutput {
        guard capabilities["tools"] != nil else { throw Failure.toolsUnavailable }
        let (result, _): ([String: JSONValue], HTTPURLResponse) = try await rpc("tools/call", ["name": .string(name), "arguments": .object(arguments)])
        guard case .array(let content) = result["content"] else { throw Failure.invalidResponse }
        let isError = result["isError"] == .bool(true)
        let text: String
        if content.count == 1, case .object(let block) = content[0], block["type"] == .string("text"),
           case .string(let value) = block["text"], result["structuredContent"] == nil, block.count == 2,
           result.keys.allSatisfy({ ["content", "isError"].contains($0) }) {
            text = value
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            text = String(decoding: try encoder.encode(result), as: UTF8.self)
        }
        let limit = 20 * 1024
        guard text.utf8.count > limit else { return .init(preview: text, isError: isError, file: nil, temporaryOriginal: nil) }
        let file = try await workspace?.saveToolOutput(text)
        let marker = "\n[… " + (file ?? "temporary result") + " …]\n"
        let half = (limit - marker.utf8.count) / 2
        let bytes = text.utf8
        var split = bytes.index(bytes.startIndex, offsetBy: half)
        while bytes[split] & 0xc0 == 0x80 { bytes.formIndex(before: &split) }
        let head = bytes[..<split]
        var tail = bytes.suffix(half)
        while let first = tail.first, first & 0xc0 == 0x80 { tail = tail.dropFirst() }
        let preview = String(decoding: head, as: UTF8.self) + marker + String(decoding: tail, as: UTF8.self)
        return .init(preview: preview, isError: isError, file: file, temporaryOriginal: file == nil ? text : nil)
    }

    private func request(_ method: String, _ params: [String: JSONValue]?, id: String?) throws -> URLRequest {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let version { request.setValue(version, forHTTPHeaderField: "MCP-Protocol-Version") }
        if let sessionID { request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id") }
        if let bearer { request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization") }
        var body: [String: JSONValue] = ["method": .string(method), "jsonrpc": .string("2.0")]
        body["id"] = id.map(JSONValue.string)
        body["params"] = params.map(JSONValue.object)
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    private func rpc<T: Decodable>(_ method: String, _ params: [String: JSONValue]?) async throws -> (T, HTTPURLResponse) {
        guard !isExpired else { throw Failure.expiredSession }
        let id = UUID().uuidString
        let (bytes, response) = try await session.bytes(for: request(method, params, id: id), delegate: RedirectPolicy())
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        if http.statusCode == 404, sessionID != nil {
            state.expire()
            throw Failure.expiredSession
        }
        guard (200..<300).contains(http.statusCode) else { throw Failure.http(http.statusCode) }
        func decode(_ data: Data) throws -> T? {
            let reply = try JSONDecoder().decode(Reply<T>.self, from: data)
            guard reply.jsonrpc == "2.0" else { throw Failure.invalidResponse }
            if let method = reply.method, reply.id == nil {
                if method == "notifications/tools/list_changed" { state.invalidateCatalog() }
                return nil
            }
            guard reply.id == id else { throw Failure.invalidResponse }
            if let error = reply.error { throw Failure.rpc(error.code, error.message) }
            guard let result = reply.result else { throw Failure.invalidResponse }
            return result
        }
        if http.mimeType == "application/json" {
            let data = try await bytes.reduce(into: Data()) { $0.append($1) }
            if let result = try decode(data) { return (result, http) }
        } else if http.mimeType == "text/event-stream" {
            for try await event in SSEEvents(bytes) where event.name == "message" && !event.data.isEmpty {
                if let result = try decode(Data(event.data.utf8)) { return (result, http) }
            }
        }
        throw Failure.invalidResponse
    }
}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
