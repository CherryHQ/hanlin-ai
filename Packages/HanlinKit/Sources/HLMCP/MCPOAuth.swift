import CryptoKit
import Foundation
import Security

/// OAuth 2.1 + PKCE (S256) discovery, dynamic client registration, token exchange, and refresh for remote MCP servers.
public enum MCPOAuth {
    public enum Failure: LocalizedError, Equatable {
        case invalidEndpoint
        case discoveryFailed
        case unsupportedPKCE
        case registrationUnavailable
        case registrationFailed
        case stateMismatch
        case missingCode
        case authorizationDenied(String)
        case tokenRequestFailed(Int, String?)
        case refreshUnavailable

        public var errorDescription: String? {
            switch self {
            case .invalidEndpoint: "Invalid OAuth endpoint."
            case .discoveryFailed: "Unable to discover OAuth authorization server metadata."
            case .unsupportedPKCE: "Authorization server does not support PKCE S256."
            case .registrationUnavailable: "Authorization server does not support dynamic client registration."
            case .registrationFailed: "Dynamic OAuth client registration failed."
            case .stateMismatch: "OAuth callback state did not match the pending request."
            case .missingCode: "OAuth callback did not contain an authorization code."
            case .authorizationDenied(let reason): "OAuth authorization failed: \(reason)"
            case .tokenRequestFailed(let status, let detail):
                detail.map { "OAuth token error \(status): \($0)" } ?? "OAuth token error \(status)."
            case .refreshUnavailable: "No refresh token or token endpoint available."
            }
        }
    }

    public struct PKCE: Equatable, Sendable {
        public let verifier: String
        public let challenge: String
        public let state: String

        public init(verifier: String, state: String) {
            self.verifier = verifier
            let digest = SHA256.hash(data: Data(verifier.utf8))
            self.challenge = Data(digest).base64URLEncodedString()
            self.state = state
        }

        public static func generate() -> PKCE {
            PKCE(verifier: randomBase64URL(byteCount: 32), state: randomBase64URL(byteCount: 24))
        }

        private static func randomBase64URL(byteCount: Int) -> String {
            var bytes = [UInt8](repeating: 0, count: byteCount)
            _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
            return Data(bytes).base64URLEncodedString()
        }
    }

    public struct ProtectedResourceMetadata: Codable, Equatable, Sendable {
        public let resource: String?
        public let authorizationServers: [String]?
        public let scopesSupported: [String]?

        enum CodingKeys: String, CodingKey {
            case resource
            case authorizationServers = "authorization_servers"
            case scopesSupported = "scopes_supported"
        }
    }

    public struct ServerMetadata: Codable, Equatable, Sendable {
        public let issuer: String?
        public let authorizationEndpoint: URL
        public let tokenEndpoint: URL
        public let registrationEndpoint: URL?
        public let codeChallengeMethodsSupported: [String]?

        enum CodingKeys: String, CodingKey {
            case issuer
            case authorizationEndpoint = "authorization_endpoint"
            case tokenEndpoint = "token_endpoint"
            case registrationEndpoint = "registration_endpoint"
            case codeChallengeMethodsSupported = "code_challenge_methods_supported"
        }
    }

    public struct DiscoveryResult: Equatable, Sendable {
        public let resource: URL
        public let server: ServerMetadata
        public let scopes: [String]
    }

    public struct TokenSet: Codable, Equatable, Sendable {
        public let accessToken: String
        public let refreshToken: String?
        public let tokenType: String
        public let scope: String?
        public let expiresAt: Date?
        public let clientID: String
        public let tokenEndpoint: URL
        public let resource: URL?

        public init(
            accessToken: String,
            refreshToken: String?,
            tokenType: String = "Bearer",
            scope: String? = nil,
            expiresAt: Date?,
            clientID: String,
            tokenEndpoint: URL,
            resource: URL?
        ) {
            self.accessToken = accessToken
            self.refreshToken = refreshToken
            self.tokenType = tokenType
            self.scope = scope
            self.expiresAt = expiresAt
            self.clientID = clientID
            self.tokenEndpoint = tokenEndpoint
            self.resource = resource
        }

        public func isExpired(leeway: TimeInterval = 60, now: Date = Date()) -> Bool {
            guard let expiresAt else { return false }
            return now.addingTimeInterval(leeway) >= expiresAt
        }
    }

    private struct DCRResponse: Decodable {
        let client_id: String
    }

    private struct TokenResponse: Decodable {
        let access_token: String
        let token_type: String?
        let expires_in: Double?
        let refresh_token: String?
        let scope: String?
    }

    private struct ErrorResponse: Decodable {
        let error: String?
        let error_description: String?
    }

    /// Parses `resource_metadata="..."` from an HTTP `WWW-Authenticate` header (RFC 9728).
    public static func parseResourceMetadataURL(from wwwAuthenticate: String, relativeTo base: URL) -> URL? {
        let pattern = #"resource_metadata="([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: wwwAuthenticate, range: NSRange(wwwAuthenticate.startIndex..., in: wwwAuthenticate)),
              let range = Range(match.range(at: 1), in: wwwAuthenticate) else {
            return nil
        }
        return URL(string: String(wwwAuthenticate[range]), relativeTo: base)?.absoluteURL
    }

    /// Discovers Protected Resource Metadata and Authorization Server Metadata for an MCP endpoint.
    public static func discover(
        endpoint: URL,
        wwwAuthenticate: String? = nil,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) async throws -> DiscoveryResult {
        guard MCPClient.accepts(endpoint) else { throw Failure.invalidEndpoint }

        var resourceCandidates: [URL] = []
        if let header = wwwAuthenticate, let advertised = parseResourceMetadataURL(from: header, relativeTo: endpoint),
           MCPClient.accepts(advertised) {
            resourceCandidates.append(advertised)
        }
        if let origin = originURL(for: endpoint) {
            let path = endpoint.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !path.isEmpty {
                resourceCandidates.append(origin.appending(path: ".well-known/oauth-protected-resource/\(path)"))
            }
            resourceCandidates.append(origin.appending(path: ".well-known/oauth-protected-resource"))
        }

        var resourceMetadata: ProtectedResourceMetadata?
        for url in resourceCandidates {
            if let decoded: ProtectedResourceMetadata = try? await fetchJSON(from: url, session: session) {
                resourceMetadata = decoded
                break
            }
        }

        let authBaseURLs: [URL]
        if let advertised = resourceMetadata?.authorizationServers?.compactMap({ URL(string: $0) }).filter(MCPClient.accepts),
           !advertised.isEmpty {
            authBaseURLs = advertised
        } else if let origin = originURL(for: endpoint) {
            authBaseURLs = [origin]
        } else {
            throw Failure.discoveryFailed
        }

        for authBase in authBaseURLs {
            for metadataURL in authServerMetadataCandidates(for: authBase) {
                guard let metadata: ServerMetadata = try? await fetchJSON(from: metadataURL, session: session),
                      MCPClient.accepts(metadata.authorizationEndpoint),
                      MCPClient.accepts(metadata.tokenEndpoint) else {
                    continue
                }
                if let methods = metadata.codeChallengeMethodsSupported, !methods.contains("S256") {
                    throw Failure.unsupportedPKCE
                }
                let resourceURL = resourceMetadata?.resource.flatMap(URL.init(string:)) ?? endpoint
                return DiscoveryResult(
                    resource: resourceURL,
                    server: metadata,
                    scopes: resourceMetadata?.scopesSupported ?? []
                )
            }
        }

        throw Failure.discoveryFailed
    }

    /// Performs OAuth 2.0 Dynamic Client Registration (RFC 7591) for a public native client.
    public static func registerClient(
        metadata: ServerMetadata,
        clientName: String = "Hanlin",
        redirectURI: String,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) async throws -> String {
        guard let endpoint = metadata.registrationEndpoint, MCPClient.accepts(endpoint) else {
            throw Failure.registrationUnavailable
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let payload: [String: Any] = [
            "client_name": clientName,
            "redirect_uris": [redirectURI],
            "grant_types": ["authorization_code", "refresh_token"],
            "response_types": ["code"],
            "token_endpoint_auth_method": "none"
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload, options: [.withoutEscapingSlashes])

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let decoded = try? JSONDecoder().decode(DCRResponse.self, from: data),
              !decoded.client_id.isEmpty else {
            throw Failure.registrationFailed
        }
        return decoded.client_id
    }

    /// Builds the OAuth 2.1 + PKCE authorization URL.
    public static func authorizationURL(
        metadata: ServerMetadata,
        clientID: String,
        redirectURI: String,
        pkce: PKCE,
        resource: URL? = nil,
        scopes: [String] = []
    ) throws -> URL {
        guard var components = URLComponents(url: metadata.authorizationEndpoint, resolvingAgainstBaseURL: false) else {
            throw Failure.invalidEndpoint
        }
        var items = components.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: pkce.state)
        ])
        if let resource {
            items.append(URLQueryItem(name: "resource", value: resource.absoluteString))
        }
        if !scopes.isEmpty {
            items.append(URLQueryItem(name: "scope", value: scopes.joined(separator: " ")))
        }
        components.queryItems = items
        guard let url = components.url else { throw Failure.invalidEndpoint }
        return url
    }

    /// Validates an OAuth redirect callback URL and extracts the authorization code.
    public static func parseCallback(url: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        if let error = value("error") {
            let detail = value("error_description").map { "\(error): \($0)" } ?? error
            throw Failure.authorizationDenied(detail)
        }
        guard value("state") == expectedState else { throw Failure.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw Failure.missingCode }
        return code
    }

    /// Exchanges an authorization code + PKCE verifier for an OAuth token set.
    public static func exchangeCode(
        code: String,
        metadata: ServerMetadata,
        clientID: String,
        redirectURI: String,
        pkce: PKCE,
        resource: URL? = nil,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) async throws -> TokenSet {
        var params: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("client_id", clientID),
            ("redirect_uri", redirectURI),
            ("code_verifier", pkce.verifier)
        ]
        if let resource {
            params.append(("resource", resource.absoluteString))
        }
        return try await requestToken(
            endpoint: metadata.tokenEndpoint,
            params: params,
            clientID: clientID,
            fallbackRefreshToken: nil,
            resource: resource,
            session: session
        )
    }

    /// Refreshes an expired or expiring token set using its `refresh_token`.
    public static func refreshToken(
        _ existing: TokenSet,
        session: URLSession = URLSession(configuration: .ephemeral)
    ) async throws -> TokenSet {
        guard let refreshToken = existing.refreshToken, !refreshToken.isEmpty else {
            throw Failure.refreshUnavailable
        }
        var params: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", existing.clientID)
        ]
        if let resource = existing.resource {
            params.append(("resource", resource.absoluteString))
        }
        return try await requestToken(
            endpoint: existing.tokenEndpoint,
            params: params,
            clientID: existing.clientID,
            fallbackRefreshToken: refreshToken,
            resource: existing.resource,
            session: session
        )
    }

    private static func requestToken(
        endpoint: URL,
        params: [(String, String)],
        clientID: String,
        fallbackRefreshToken: String?,
        resource: URL?,
        session: URLSession
    ) async throws -> TokenSet {
        guard MCPClient.accepts(endpoint) else { throw Failure.invalidEndpoint }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(formEncoded(params).utf8)

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw Failure.tokenRequestFailed(0, nil) }
        guard (200...299).contains(http.statusCode) else {
            let err = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            let detail = [err?.error, err?.error_description].compactMap { $0 }.joined(separator: ": ")
            throw Failure.tokenRequestFailed(http.statusCode, detail.isEmpty ? nil : detail)
        }
        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        let expiresAt = decoded.expires_in.map { Date().addingTimeInterval($0) }
        return TokenSet(
            accessToken: decoded.access_token,
            refreshToken: decoded.refresh_token ?? fallbackRefreshToken,
            tokenType: decoded.token_type ?? "Bearer",
            scope: decoded.scope,
            expiresAt: expiresAt,
            clientID: clientID,
            tokenEndpoint: endpoint,
            resource: resource
        )
    }

    private static func fetchJSON<T: Decodable>(from url: URL, session: URLSession) async throws -> T {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw Failure.discoveryFailed
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private static func originURL(for url: URL) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url
    }

    private static func authServerMetadataCandidates(for authBase: URL) -> [URL] {
        guard let origin = originURL(for: authBase) else { return [] }
        let trimmedPath = authBase.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if trimmedPath.isEmpty {
            return [
                origin.appending(path: ".well-known/oauth-authorization-server"),
                origin.appending(path: ".well-known/openid-configuration")
            ]
        }
        return [
            origin.appending(path: ".well-known/oauth-authorization-server/\(trimmedPath)"),
            origin.appending(path: ".well-known/openid-configuration/\(trimmedPath)"),
            authBase.appending(path: ".well-known/openid-configuration")
        ]
    }

    private static func formEncoded(_ pairs: [(String, String)]) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=/?")
        return pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
