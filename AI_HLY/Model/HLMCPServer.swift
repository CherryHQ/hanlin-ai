import Foundation
import HLFoundation
import HLMCP
import SwiftData

@Model
final class HLMCPServer {
    var id: UUID = UUID()
    var name: String = ""
    var endpoint: String = ""
    var usesBearerToken: Bool = false
    var usesOAuth: Bool = false
    var chatMode: String = "deferred"

    init(name: String, endpoint: String) {
        self.name = name
        self.endpoint = endpoint
    }

    static let credentials = KeychainStore(service: "Hanlin.MCP")
    static let oauthCallbackScheme = "hanlin"
    static let oauthRedirectURI = "hanlin://oauth/mcp"

    var credentialAccount: String { id.uuidString + "|" + endpoint }
    var oauthAccount: String { id.uuidString + "|oauth|" + endpoint }
    var activeCredentialAccount: String? {
        if usesOAuth { return oauthAccount }
        if usesBearerToken { return credentialAccount }
        return nil
    }
}

extension HLMCPServer {
    var chatServer: MCPChatSession.Server? {
        guard let mode = MCPChatSession.Mode(rawValue: chatMode), let url = URL(string: endpoint), MCPClient.accepts(url) else { return nil }
        return .init(id: id, name: name, endpoint: url, mode: mode, credentialAccount: activeCredentialAccount)
    }

    static func resolveBearer(for account: String, session: URLSession = URLSession(configuration: .ephemeral)) async throws -> String {
        guard let data = try credentials.data(for: account) else { throw URLError(.userAuthenticationRequired) }
        if account.contains("|oauth|") {
            let tokenSet = try JSONDecoder().decode(MCPOAuth.TokenSet.self, from: data)
            if tokenSet.isExpired() {
                let refreshed = try await MCPOAuth.refreshToken(tokenSet, session: session)
                try credentials.set(JSONEncoder().encode(refreshed), for: account)
                return refreshed.accessToken
            }
            return tokenSet.accessToken
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func connectChat(_ server: MCPChatSession.Server) async throws -> MCPClient {
        let token: String? = if let account = server.credentialAccount {
            try await resolveBearer(for: account)
        } else {
            nil
        }
        return try await MCPClient.connect(endpoint: server.endpoint, bearer: token)
    }
}
