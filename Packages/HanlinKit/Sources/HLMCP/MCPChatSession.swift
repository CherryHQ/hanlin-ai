import CryptoKit
import Foundation
import HLFoundation
import HLRuntime

/// Each model run gets its own set of discovered tools.
public actor MCPChatSession {
    public enum Mode: String, Sendable { case deferred, direct, codemode }
    public struct Server: Equatable, Sendable {
        public let id: UUID
        public let name: String
        public let endpoint: URL
        public let mode: Mode
        public let credentialAccount: String?
        public init(id: UUID, name: String, endpoint: URL, mode: Mode, credentialAccount: String? = nil) {
            self.id = id
            self.name = name
            self.endpoint = endpoint
            self.mode = mode
            self.credentialAccount = credentialAccount
        }
    }
    public struct Target: Sendable {
        public let server: Server
        public let tool: MCPClient.Tool
        public let alias: String
        fileprivate let generation: UUID
    }

    private let connect: @Sendable (Server) async throws -> MCPClient
    private var servers: [UUID: Server] = [:]
    private struct Catalog {
        let client: MCPClient
        let tools: [MCPClient.Tool]
        let revision: UUID
        let generation = UUID()
        var current: Bool { !client.isExpired && client.catalogRevision == revision }
    }
    private var catalogs: [UUID: Catalog] = [:]
    private var exposed: [String: Target] = [:]

    public init(connect: @escaping @Sendable (Server) async throws -> MCPClient) { self.connect = connect }

    public func configure(_ list: [Server]) {
        let current = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        catalogs = catalogs.filter { current[$0.key] == servers[$0.key] }
        exposed = exposed.filter { current[$0.value.server.id] == $0.value.server }
        servers = current
    }

    public func definitions() async throws -> [JSONValue] {
        let ordered = servers.values.sorted { $0.id.uuidString < $1.id.uuidString }
        guard !ordered.isEmpty else { return [] }
        var descriptions: [String] = []
        for server in ordered {
            var description = server.name + " (" + server.id.uuidString + ")"
            if server.mode == .direct {
                do { _ = try await discover(serverID: server.id, query: "") }
                catch {
                    try Task.checkCancellation()
                    description += " [catalog unavailable]"
                }
            }
            descriptions.append(description)
        }
        exposed = exposed.filter { catalogs[$0.value.server.id]?.current == true }
        let search = Self.definition("tool_search", "Load matching MCP tools for the next turn. Servers: " + descriptions.joined(separator: ", "), [
            "type": .string("object"), "required": .array([.string("server")]),
            "properties": .object(["server": .object(["type": .string("string"), "description": .string("Server UUID")]),
                                   "query": .object(["type": .string("string"), "description": .string("Optional tool name or description substring")])])
        ])
        var defs: [JSONValue] = [search]
        let codeServers = ordered.filter { $0.mode == .codemode }
        if !codeServers.isEmpty {
            let codeDesc = codeServers.map { $0.name + " (" + $0.id.uuidString + ")" }.joined(separator: ", ")
            defs.append(Self.definition(
                "mcp_codemode",
                "Run an async JavaScript snippet in an isolated offline worker with `mcp.tools()` and `await mcp.call(name, args)` against a codemode MCP server and return the aggregated result. Servers: " + codeDesc,
                [
                    "type": .string("object"),
                    "required": .array([.string("server"), .string("code")]),
                    "properties": .object([
                        "server": .object(["type": .string("string"), "description": .string("Server UUID")]),
                        "code": .object(["type": .string("string"), "description": .string("Async JavaScript body using `await mcp.call(...)`, returning a summary or calling console.log")])
                    ])
                ]
            ))
        }
        return defs + exposed.values.sorted { $0.alias < $1.alias }.map {
            Self.definition($0.alias, $0.server.name + " / " + $0.tool.name + "\n" + ($0.tool.description ?? ""), $0.tool.inputSchema)
        }
    }

    public func discover(serverID: UUID, query: String) async throws -> [String] {
        guard let server = servers[serverID] else { throw MCPClient.Failure.unavailable("server") }
        let catalog: Catalog
        if let cached = catalogs[serverID], cached.current { catalog = cached }
        else {
            let client: MCPClient
            if let cached = catalogs[serverID], !cached.client.isExpired { client = cached.client }
            else { client = try await connect(server) }

            let revision = client.catalogRevision
            let tools = try await client.listTools()
            try Task.checkCancellation()
            guard servers[serverID] == server else { throw MCPClient.Failure.unavailable("server") }
            guard !client.isExpired else { throw MCPClient.Failure.expiredSession }
            guard revision == client.catalogRevision else { throw MCPClient.Failure.changedCatalog }
            catalog = Catalog(client: client, tools: tools, revision: revision)
            catalogs[serverID] = catalog
            exposed = exposed.filter { $0.value.server.id != serverID }
        }
        var matches: [String] = []
        for tool in catalog.tools where query.isEmpty || tool.name.localizedCaseInsensitiveContains(query) ||
                tool.description?.localizedCaseInsensitiveContains(query) == true {
            let digest = SHA256.hash(data: Data((server.id.uuidString + "/" + tool.name).utf8))
            let alias = "mcp_" + digest.prefix(16).map { String(format: "%02x", $0) }.joined()
            exposed[alias] = Target(server: server, tool: tool, alias: alias, generation: catalog.generation)
            matches.append(alias + " = " + tool.name)
        }
        return matches
    }

    public func target(_ alias: String) -> Target? { exposed[alias] }
    public func server(_ id: UUID) -> Server? { servers[id] }

    public func runCodeMode(
        serverID: UUID,
        code: String,
        workspace: RunWorkspace?,
        timeout: Duration = .seconds(10)
    ) async throws -> MCPClient.ToolOutput {
        try Task.checkCancellation()
        guard let server = servers[serverID], server.mode == .codemode else {
            throw MCPClient.Failure.unavailable("codemode")
        }
        if catalogs[serverID]?.current != true {
            _ = try await discover(serverID: serverID, query: "")
        }
        guard let catalog = catalogs[serverID], catalog.current else {
            throw MCPClient.Failure.expiredSession
        }
        return try await MCPCodeMode.run(
            code: code,
            client: catalog.client,
            tools: catalog.tools,
            workspace: workspace,
            timeout: timeout
        )
    }

    /// The caller presents this exact target and arguments to the user before invoking.
    public func invoke(_ target: Target, arguments: [String: JSONValue], workspace: RunWorkspace?) async throws -> MCPClient.ToolOutput {
        try Task.checkCancellation()
        guard servers[target.server.id] == target.server, exposed[target.alias]?.server == target.server,
              let catalog = catalogs[target.server.id] else { throw MCPClient.Failure.unavailable("tool") }
        guard !catalog.client.isExpired else { throw MCPClient.Failure.expiredSession }
        guard catalog.current, catalog.generation == target.generation else { throw MCPClient.Failure.changedCatalog }
        return try await catalog.client.callTool(target.tool.name, arguments: arguments, workspace: workspace)
    }

    private static func definition(_ name: String, _ description: String, _ parameters: [String: JSONValue]) -> JSONValue {
        .object(["type": .string("function"), "function": .object([
            "name": .string(name), "description": .string(description), "parameters": .object(parameters)
        ])])
    }
}
