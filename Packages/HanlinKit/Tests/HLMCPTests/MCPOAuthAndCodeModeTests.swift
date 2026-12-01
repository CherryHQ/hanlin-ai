import Foundation
import HLFoundation
import Testing
@testable import HLMCP

private final class OAuthMockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private func makeMockSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [OAuthMockURLProtocol.self]
    return URLSession(configuration: config)
}

private func requestBodyData(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count <= 0 { break }
        data.append(buffer, count: count)
    }
    return data
}

@Suite(.serialized)
struct MCPOAuthAndCodeModeTests {
@Test func oauthDiscoveryDCRPKCEExchangeAndRefresh() async throws {
    let session = makeMockSession()
    let endpoint = try #require(URL(string: "https://mcp.example.com/v1/stream"))
    let header = #"Bearer resource_metadata="https://mcp.example.com/.well-known/oauth-protected-resource""#

    OAuthMockURLProtocol.handler = { request in
        let url = try #require(request.url)
        let body = String(decoding: requestBodyData(request), as: UTF8.self)
        func json(_ status: Int, _ dict: [String: Any]) throws -> (HTTPURLResponse, Data) {
            let data = try JSONSerialization.data(withJSONObject: dict)
            let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            return (resp, data)
        }

        switch url.path {
        case "/.well-known/oauth-protected-resource":
            return try json(200, [
                "resource": "https://mcp.example.com/v1/stream",
                "authorization_servers": ["https://auth.example.com"],
                "scopes_supported": ["mcp:tools", "mcp:read"]
            ])
        case "/.well-known/oauth-authorization-server":
            return try json(200, [
                "issuer": "https://auth.example.com",
                "authorization_endpoint": "https://auth.example.com/authorize",
                "token_endpoint": "https://auth.example.com/token",
                "registration_endpoint": "https://auth.example.com/register",
                "code_challenge_methods_supported": ["S256"]
            ])
        case "/register":
            #expect(body.contains("hanlin://oauth/mcp"))
            return try json(201, ["client_id": "hanlin-dcr-123"])
        case "/token":
            if body.contains("grant_type=authorization_code") {
                #expect(body.contains("code=auth-code-xyz"))
                #expect(body.contains("code_verifier=fixed-verifier-for-test"))
                return try json(200, [
                    "access_token": "tok-access-1",
                    "refresh_token": "tok-refresh-1",
                    "token_type": "Bearer",
                    "expires_in": 3600,
                    "scope": "mcp:tools"
                ])
            } else {
                #expect(body.contains("grant_type=refresh_token"))
                #expect(body.contains("refresh_token=tok-refresh-1"))
                return try json(200, [
                    "access_token": "tok-access-2",
                    "token_type": "Bearer",
                    "expires_in": 3600
                ])
            }
        default:
            return try json(404, ["error": "not_found"])
        }
    }

    let discovery = try await MCPOAuth.discover(endpoint: endpoint, wwwAuthenticate: header, session: session)
    #expect(discovery.server.authorizationEndpoint.absoluteString == "https://auth.example.com/authorize")
    #expect(discovery.scopes == ["mcp:tools", "mcp:read"])

    let clientID = try await MCPOAuth.registerClient(metadata: discovery.server, redirectURI: "hanlin://oauth/mcp", session: session)
    #expect(clientID == "hanlin-dcr-123")

    let pkce = MCPOAuth.PKCE(verifier: "fixed-verifier-for-test", state: "state-abc")
    let authURL = try MCPOAuth.authorizationURL(
        metadata: discovery.server,
        clientID: clientID,
        redirectURI: "hanlin://oauth/mcp",
        pkce: pkce,
        resource: discovery.resource,
        scopes: discovery.scopes
    )
    let components = try #require(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
    let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    #expect(items["code_challenge_method"] == "S256")
    #expect(items["code_challenge"] == pkce.challenge)
    #expect(items["state"] == "state-abc")
    #expect(items["client_id"] == "hanlin-dcr-123")

    #expect(throws: MCPOAuth.Failure.stateMismatch) {
        _ = try MCPOAuth.parseCallback(url: URL(string: "hanlin://oauth/mcp?code=ok&state=wrong")!, expectedState: "state-abc")
    }
    let code = try MCPOAuth.parseCallback(url: URL(string: "hanlin://oauth/mcp?code=auth-code-xyz&state=state-abc")!, expectedState: "state-abc")
    #expect(code == "auth-code-xyz")

    let tokens = try await MCPOAuth.exchangeCode(
        code: code,
        metadata: discovery.server,
        clientID: clientID,
        redirectURI: "hanlin://oauth/mcp",
        pkce: pkce,
        resource: discovery.resource,
        session: session
    )
    #expect(tokens.accessToken == "tok-access-1")
    #expect(tokens.refreshToken == "tok-refresh-1")
    #expect(!tokens.isExpired())

    let refreshed = try await MCPOAuth.refreshToken(tokens, session: session)
    #expect(refreshed.accessToken == "tok-access-2")
    #expect(refreshed.refreshToken == "tok-refresh-1")
}

@Test func mcpCodeModeOrchestratesMultipleToolCallsAndEnforcesLimit() async throws {
    let session = makeMockSession()
    let endpoint = try #require(URL(string: "http://127.0.0.1:8080/mcp"))

    OAuthMockURLProtocol.handler = { request in
        let url = try #require(request.url)
        let data = requestBodyData(request)
        let jsonObj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let method = jsonObj["method"] as? String ?? ""
        let id = jsonObj["id"] as? String ?? "1"
        let params = jsonObj["params"] as? [String: Any] ?? [:]

        func reply(_ result: [String: Any]) throws -> (HTTPURLResponse, Data) {
            let payload: [String: Any] = ["jsonrpc": "2.0", "id": id, "result": result]
            let out = try JSONSerialization.data(withJSONObject: payload)
            let resp = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json", "Mcp-Session-Id": "sess-1"]
            )!
            return (resp, out)
        }

        switch method {
        case "initialize":
            return try reply(["protocolVersion": "2025-11-25", "capabilities": ["tools": [:]]])
        case "notifications/initialized":
            let resp = HTTPURLResponse(url: url, statusCode: 202, httpVersion: nil, headerFields: nil)!
            return (resp, Data())
        case "tools/list":
            return try reply([
                "tools": [
                    ["name": "add", "description": "Add numbers", "inputSchema": ["type": "object"]],
                    ["name": "tag", "description": "Tag value", "inputSchema": ["type": "object"]]
                ]
            ])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            if name == "add" {
                let a = args["a"] as? Int ?? 0
                let b = args["b"] as? Int ?? 0
                return try reply(["content": [["type": "text", "text": #"{"sum":\#(a + b)}"#]]])
            } else {
                let v = args["value"] as? Int ?? 0
                return try reply(["content": [["type": "text", "text": "item-\(v)"]]])
            }
        default:
            return try reply([:])
        }
    }

    let serverID = UUID()
    let chatSession = MCPChatSession { server in
        try await MCPClient.connect(endpoint: server.endpoint, session: session)
    }
    await chatSession.configure([.init(id: serverID, name: "Calc", endpoint: endpoint, mode: .codemode)])

    let defs = try await chatSession.definitions()
    let hasCodeMode = defs.contains { def in
        if case .object(let obj) = def,
           case .object(let fn) = obj["function"],
           case .string(let name) = fn["name"] {
            return name == "mcp_codemode"
        }
        return false
    }
    #expect(hasCodeMode)

    let output = try await chatSession.runCodeMode(
        serverID: serverID,
        code: """
        const names = mcp.tools().map(t => t.name);
        const first = await mcp.call('add', { a: 10, b: 32 });
        const tagged = await mcp.call('tag', { value: first.sum });
        return { count: names.length, tagged: tagged };
        """,
        workspace: nil
    )
    #expect(!output.isError)
    #expect(output.preview.contains("item-42"))
    #expect(output.preview.contains("\"count\": 2"))

    // Verify synchronous infinite loop is forcibly terminated by the isolated WebKit Worker watchdog.
    await #expect(throws: MCPCodeMode.Failure.timedOut) {
        _ = try await chatSession.runCodeMode(
            serverID: serverID,
            code: "while (true) {}",
            workspace: nil,
            timeout: .milliseconds(400)
        )
    }

    // Verify strict offline CSP blocks direct network requests from codemode scripts.
    let blockedFetch = try await chatSession.runCodeMode(
        serverID: serverID,
        code: """
        try {
            await fetch('https://example.com');
            return 'unexpected-success';
        } catch (err) {
            return 'blocked:' + String(err);
        }
        """,
        workspace: nil
    )
    #expect(!blockedFetch.isError)
    #expect(blockedFetch.preview.hasPrefix("blocked:"))
}
}
