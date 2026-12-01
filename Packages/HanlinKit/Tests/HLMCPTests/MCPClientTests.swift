import Foundation
import Testing
import os
import HLMCP
import HLRuntime

private final class Fixture: URLProtocol, @unchecked Sendable {
    static let recoveryLog = OSAllocatedUnfairLock(initialState: [String: [String]]())
    static let long = "HEAD" + String(repeating: "汉🪴", count: 4200) + "TAIL"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let data: Data
        if let body = request.httpBody { data = body }
        else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 1024)
            var body = Data()
            while true {
                let n = stream.read(&bytes, maxLength: bytes.count)
                if n <= 0 { break }
                body.append(contentsOf: bytes.prefix(n))
            }
            data = body
        } else { data = Data() }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let method = body["method"] as? String ?? ""
        let scenario = request.url!.lastPathComponent
        let recovery = scenario.hasPrefix("recover-")
        if recovery {
            Self.recoveryLog.withLock { $0[scenario, default: []].append(method) }
            if method == "initialize" { #expect(request.value(forHTTPHeaderField: "Mcp-Session-Id") == nil) }
        }
        var notification = "notifications/message"
        var status = 200, mime = "application/json"
        var result: [String: Any] = [:]
        var headers = [String: String]()
        let params = body["params"] as? [String: Any]
        if method != "initialize" {
            #expect(request.value(forHTTPHeaderField: "Mcp-Session-Id") == "fixture")
            #expect(request.value(forHTTPHeaderField: "MCP-Protocol-Version") == "2025-11-25")
        }
        switch method {
        case "initialize":
            headers["Mcp-Session-Id"] = "fixture"
            result = ["protocolVersion": "2025-11-25", "capabilities": ["tools": [:], "resources": [:], "prompts": [:]], "serverInfo": ["name": "fixture", "version": "1"]]
        case "notifications/initialized":
            #expect(body["id"] == nil)
            status = 202
        case "tools/list":
            let first = params?["cursor"] == nil
            result = ["tools": [["name": first ? "one" : "two", "inputSchema": ["type": "object"]]]]
            if first { result["nextCursor"] = "second" }
        case "resources/list":
            let first = params?["cursor"] == nil
            result = ["resources": [["name": first ? "a" : "b", "uri": first ? "fixture:a" : "fixture:b"]]]
            if first { result["nextCursor"] = "more" }
        case "resources/read":
            #expect(params?["uri"] as? String == "fixture:b")
            result = ["contents": [["uri": "fixture:t", "text": "中文"], ["uri": "fixture:b", "blob": "AQI="]]]
        case "prompts/list":
            result = ["prompts": [["name": "welcome", "arguments": [["name": "person", "required": true]]]]]
        case "prompts/get":
            #expect(params?["name"] as? String == "welcome")
            #expect(params?["arguments"] as? [String: String] == ["person": "晓"])
            result = ["messages": [["role": "user", "content": ["type": "text", "text": "你好，晓"]]]]
        case "tools/call":
            if recovery {
                let calls = Self.recoveryLog.withLock { $0[scenario, default: []].filter { $0 == method }.count }
                if calls == 1 { status = 404 }
                if calls == 2 { notification = "notifications/tools/list_changed" }
            }
            mime = "text/event-stream"
            result = ["content": [["type": "text", "text": Self.long]], "isError": true]
        default: status = 400
        }
        headers["Content-Type"] = mime
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if status == 200 {
            let payload = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": body["id"] ?? "", "result": result])
            if mime == "text/event-stream" {
                client?.urlProtocol(self, didLoad: Data(("data: {\"jsonrpc\":\"2.0\",\"method\":\"\(notification)\"}\n\ndata: " + String(decoding: payload, as: UTF8.self) + "\n\n").utf8))
            } else { client?.urlProtocol(self, didLoad: payload) }
        }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Test func toolCallUsesNegotiatedSessionAndKeepsTheCompleteUnicodeResult() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let client = try await MCPClient.connect(endpoint: URL(string: "https://fixture.invalid/mcp")!, session: session)
    #expect(try await client.listTools().map(\.name) == ["one", "two"])
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let output = try await client.callTool("one", arguments: [:], workspace: RunWorkspace(documents: directory))
    #expect(output.isError && output.preview.utf8.count <= 20 * 1024)
    #expect(output.preview.hasPrefix("HEAD") && output.preview.hasSuffix("TAIL") && !output.preview.contains("�"))
    let path = try #require(output.file)
    #expect(try String(contentsOf: directory.appending(path: path), encoding: .utf8) == Fixture.long)
    let temporary = try await client.callTool("one", arguments: [:], workspace: nil)
    #expect(temporary.file == nil && temporary.temporaryOriginal == Fixture.long)
}

@Test func endpointValidationAllowsTLSAndLocalFixtures() {
    for url in ["https://example.org/mcp", "http://127.0.0.1:9000/mcp", "http://[::1]/mcp"] {
        #expect(MCPClient.accepts(URL(string: url)!))
    }
    for url in ["http://example.org/mcp", "https://token@example.org/mcp", "file:///tmp/mcp", "https://example.org/mcp#x"] {
        #expect(!MCPClient.accepts(URL(string: url)!))
    }
}

@Test func resourceAndPromptRequestsPreserveURIsBytesAndArguments() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    let client = try await MCPClient.connect(endpoint: URL(string: "https://fixture.invalid/mcp")!, session: session)
    let resources = try await client.listResources()
    #expect(resources.map(\.uri) == ["fixture:a", "fixture:b"])
    let contents = try await client.readResource(uri: "fixture:b")
    #expect(contents.map(\.text) == ["中文", nil])
    #expect(contents.last?.blob == Data([1, 2]))
    let prompts = try await client.listPrompts()
    #expect(prompts.first?.arguments?.first?.required == true)
    let messages = try await client.getPrompt(name: "welcome", arguments: ["person": "晓"])
    #expect(messages.first?.role == "user" && messages.first?.content["text"] == .string("你好，晓"))
}

@Test func chatDiscoversOnlyRequestedToolsAndRevokesOldTargets() async throws {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    let http = URLSession(configuration: config)
    defer { http.invalidateAndCancel() }
    let url = URL(string: "https://fixture.invalid/mcp")!
    let client = try await MCPClient.connect(endpoint: url, session: http)
    let run = MCPChatSession { _ in client }
    let first = MCPChatSession.Server(id: UUID(), name: "A", endpoint: url, mode: .deferred)
    let second = MCPChatSession.Server(id: UUID(), name: "B", endpoint: url, mode: .direct)
    await run.configure([first])
    #expect(try await run.definitions().count == 1)
    let found = try await run.discover(serverID: first.id, query: "one")
    let alias = try #require(found.first?.components(separatedBy: " = ").first)
    let target = try #require(await run.target(alias))
    #expect(target.tool.name == "one")
    await run.configure([first, second])
    #expect(try await run.definitions().count == 4)
    #expect(try await run.invoke(target, arguments: [:], workspace: nil).temporaryOriginal == Fixture.long)
    await run.configure([second])
    #expect(await run.target(alias) == nil)
    await #expect(throws: MCPClient.Failure.unavailable("tool")) {
        try await run.invoke(target, arguments: [:], workspace: nil)
    }
}

@Test func expiredChatSessionAndCatalogChangesRequireFreshDiscoveryAndApproval() async throws {
    let scenario = "recover-" + UUID().uuidString
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [Fixture.self]
    let session = URLSession(configuration: config)
    defer {
        session.invalidateAndCancel()
        _ = Fixture.recoveryLog.withLock { $0.removeValue(forKey: scenario) }
    }
    let url = URL(string: "https://fixture.invalid/" + scenario)!
    let run = MCPChatSession { _ in try await MCPClient.connect(endpoint: url, session: session) }
    let server = MCPChatSession.Server(id: UUID(), name: "fixture", endpoint: url, mode: .deferred)
    await run.configure([server])
    func discover() async throws -> MCPChatSession.Target {
        let matches = try await run.discover(serverID: server.id, query: "one")
        let name = try #require(matches.first?.components(separatedBy: " = ").first)
        return try #require(await run.target(name))
    }
    let first = try await discover()
    await #expect(throws: MCPClient.Failure.expiredSession) {
        try await run.invoke(first, arguments: [:], workspace: nil)
    }
    #expect(try await run.definitions().count == 1)
    let second = try await discover()
    await #expect(throws: MCPClient.Failure.changedCatalog) {
        try await run.invoke(first, arguments: [:], workspace: nil)
    }
    _ = try await run.invoke(second, arguments: [:], workspace: nil)
    await #expect(throws: MCPClient.Failure.changedCatalog) {
        try await run.invoke(second, arguments: [:], workspace: nil)
    }
    let third = try await discover()
    _ = try await run.invoke(third, arguments: [:], workspace: nil)
    let methods = Fixture.recoveryLog.withLock { $0[scenario, default: []] }
    #expect(methods.filter { $0 == "initialize" }.count == 2)
    #expect(methods.filter { $0 == "tools/list" }.count == 6) // two pages per discovery
    #expect(methods.filter { $0 == "tools/call" }.count == 3)
}
