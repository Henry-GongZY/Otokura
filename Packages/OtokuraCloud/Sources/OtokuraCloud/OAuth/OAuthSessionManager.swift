import Foundation
import OtokuraCore

/// Manages OAuth2 PKCE / Implicit login, Keychain token persistence, and single-flight refresh token renewal.
public actor OAuthSessionManager {
    public nonisolated let accountID: UUID
    public nonisolated let configuration: OAuthProviderConfiguration

    private let keychain: KeychainStore
    private let authenticator: any OAuthWebAuthenticator
    private let transport: any OAuthHTTPTransport
    private let now: @Sendable () -> Date
    private let expiryLeeway: TimeInterval

    private var cachedToken: OAuthToken?
    private var inFlightRefresh: Task<OAuthToken, any Error>?

    public init(
        accountID: UUID,
        configuration: OAuthProviderConfiguration,
        keychain: KeychainStore,
        authenticator: any OAuthWebAuthenticator = ASWebAuthSessionAuthenticator(),
        transport: any OAuthHTTPTransport = URLSessionHTTPTransport(),
        expiryLeeway: TimeInterval = 60,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.accountID = accountID
        self.configuration = configuration
        self.keychain = keychain
        self.authenticator = authenticator
        self.transport = transport
        self.expiryLeeway = expiryLeeway
        self.now = now
    }

    /// Builds the OAuth2 authorization URL with PKCE S256 challenge and CSRF `state`.
    public nonisolated func buildAuthorizationURL(pkce: PKCEChallenge, state: String) throws -> URL {
        guard var components = URLComponents(
            url: configuration.authorizationEndpoint,
            resolvingAgainstBaseURL: false
        ) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid authorization endpoint")
        }
        var items = components.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "response_type", value: configuration.usesImplicitGrant ? "token" : "code"),
            URLQueryItem(name: "client_id", value: configuration.clientID),
            URLQueryItem(name: "redirect_uri", value: configuration.redirectURI.absoluteString),
            URLQueryItem(name: "state", value: state),
        ])
        if !configuration.usesImplicitGrant {
            items.append(contentsOf: [
                URLQueryItem(name: "code_challenge", value: pkce.codeChallenge),
                URLQueryItem(name: "code_challenge_method", value: pkce.method),
            ])
        }
        if !configuration.scopes.isEmpty {
            items.append(URLQueryItem(
                name: "scope",
                value: configuration.scopes.joined(separator: configuration.scopeSeparator)))
        }
        for key in configuration.extraAuthorizationParameters.keys.sorted() {
            items.append(URLQueryItem(name: key, value: configuration.extraAuthorizationParameters[key]))
        }
        components.queryItems = items
        guard let url = components.url else {
            throw CloudProviderError.unsupportedOperation(description: "Failed to build authorization URL")
        }
        return url
    }

    /// Executes the interactive PKCE authorization flow and persists the resulting tokens in Keychain.
    @discardableResult
    public func authorize(
        pkce: PKCEChallenge = .generate(),
        state: String = PKCEChallenge.generateState()
    ) async throws -> OAuthToken {
        guard let callbackScheme = configuration.redirectURI.scheme, !callbackScheme.isEmpty else {
            throw CloudProviderError.unsupportedOperation(description: "Redirect URI must have a scheme")
        }
        let authURL = try buildAuthorizationURL(pkce: pkce, state: state)
        let callbackURL = try await authenticator.authenticate(url: authURL, callbackScheme: callbackScheme)
        let token: OAuthToken
        if configuration.usesImplicitGrant {
            token = try extractImplicitToken(from: callbackURL, expectedState: state)
        } else {
            let code = try extractAuthorizationCode(from: callbackURL, expectedState: state)
            token = try await exchangeAuthorizationCode(code, codeVerifier: pkce.codeVerifier)
        }
        try persistToken(token)
        return token
    }

    /// Persists an externally obtained token into memory and `KeychainStore`.
    public func storeToken(_ token: OAuthToken) throws {
        try persistToken(token)
    }

    /// Returns a valid bearer access token, automatically refreshing when expired or when `forceRefresh` is `true`.
    public func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        if !forceRefresh {
            if let token = cachedToken, !token.isExpired(at: now(), leeway: expiryLeeway) {
                return token.accessToken
            }
            if cachedToken == nil, let storedAccess = try? keychain.read(accountID: accountID, field: .accessToken),
               !storedAccess.isEmpty {
                let storedRefresh = try? keychain.read(accountID: accountID, field: .refreshToken)
                cachedToken = OAuthToken(accessToken: storedAccess, refreshToken: storedRefresh)
                return storedAccess
            }
        }
        let refreshed = try await refreshAccessToken()
        return refreshed.accessToken
    }

    /// Refreshes the access token using the stored refresh token, coalescing concurrent refresh calls.
    @discardableResult
    public func refreshAccessToken() async throws -> OAuthToken {
        if let existing = inFlightRefresh {
            return try await existing.value
        }

        let refreshToken = cachedToken?.refreshToken
            ?? (try? keychain.read(accountID: accountID, field: .refreshToken))
        guard let refreshToken, !refreshToken.isEmpty else {
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }

        let task = Task<OAuthToken, any Error> {
            try await self.performTokenRefresh(refreshToken: refreshToken)
        }
        inFlightRefresh = task
        defer { inFlightRefresh = nil }

        let updated = try await task.value
        try persistToken(updated)
        return updated
    }

    /// Clears cached credentials and removes stored OAuth tokens from Keychain.
    public func signOut() throws {
        cachedToken = nil
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        try keychain.delete(accountID: accountID, field: .accessToken)
        try keychain.delete(accountID: accountID, field: .refreshToken)
    }

    /// Sends `request` with a valid Bearer token, retrying once after refreshing on HTTP 401.
    public func authorizedData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let token = try await validAccessToken(forceRefresh: false)
        var signed = request
        signed.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport.data(for: signed)
        guard response.statusCode == 401 else {
            return (data, response)
        }
        let refreshedToken = try await validAccessToken(forceRefresh: true)
        var retried = request
        retried.setValue("Bearer \(refreshedToken)", forHTTPHeaderField: "Authorization")
        return try await transport.data(for: retried)
    }

    /// Sends `request` directly through the underlying HTTP transport without attaching `Authorization`.
    /// Used for pre-signed CDN download links (Baidu `dlink`, Aliyun OSS URLs).
    public func rawData(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await transport.data(for: request)
    }

    // MARK: - Token endpoint helpers

    private func extractImplicitToken(from callbackURL: URL, expectedState: String) throws -> OAuthToken {
        let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        var params: [String: String] = [:]
        for item in components?.queryItems ?? [] {
            if let value = item.value { params[item.name] = value }
        }
        if let fragment = components?.fragment, !fragment.isEmpty {
            var fragComponents = URLComponents()
            fragComponents.query = fragment
            for item in fragComponents.queryItems ?? [] {
                if let value = item.value { params[item.name] = value }
            }
        }
        if let errorCode = params["error"] {
            if errorCode == "access_denied" { throw CloudProviderError.cancelled }
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        if let returnedState = params["state"], returnedState != expectedState {
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        guard let accessToken = params["access_token"], !accessToken.isEmpty else {
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        let expiresAt = params["expires_in"].flatMap(Double.init).map { now().addingTimeInterval($0) }
        return OAuthToken(
            accessToken: accessToken,
            refreshToken: params["refresh_token"],
            tokenType: params["token_type"] ?? "Bearer",
            expiresAt: expiresAt,
            scope: params["scope"]
        )
    }

    private func extractAuthorizationCode(from callbackURL: URL, expectedState: String) throws -> String {
        let queryItems = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let params = Dictionary(queryItems.compactMap { item in
            item.value.map { (item.name, $0) }
        }, uniquingKeysWith: { _, latest in latest })

        if let errorCode = params["error"] {
            if errorCode == "access_denied" {
                throw CloudProviderError.cancelled
            }
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        guard params["state"] == expectedState else {
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        guard let code = params["code"], !code.isEmpty else {
            throw CloudProviderError.unauthorized(provider: configuration.providerName)
        }
        return code
    }

    private func exchangeAuthorizationCode(_ code: String, codeVerifier: String) async throws -> OAuthToken {
        var form: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", configuration.redirectURI.absoluteString),
            ("client_id", configuration.clientID),
            ("code_verifier", codeVerifier),
        ]
        if let secret = configuration.clientSecret, !secret.isEmpty {
            form.append(("client_secret", secret))
        }
        return try await requestToken(formFields: form, fallbackRefreshToken: nil)
    }

    private func performTokenRefresh(refreshToken: String) async throws -> OAuthToken {
        var form: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", configuration.clientID),
        ]
        if let secret = configuration.clientSecret, !secret.isEmpty {
            form.append(("client_secret", secret))
        }
        return try await requestToken(formFields: form, fallbackRefreshToken: refreshToken)
    }

    private func requestToken(
        formFields: [(String, String)],
        fallbackRefreshToken: String?
    ) async throws -> OAuthToken {
        var request = URLRequest(url: configuration.tokenEndpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch configuration.tokenRequestFormat {
        case .formURLEncoded:
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Self.encodeForm(formFields)
        case .json:
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let dictionary = Dictionary(formFields, uniquingKeysWith: { _, latest in latest })
            request.httpBody = try JSONSerialization.data(withJSONObject: dictionary)
        }

        let (data, response) = try await transport.data(for: request)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 400 || response.statusCode == 401 || response.statusCode == 403 {
                throw CloudProviderError.unauthorized(provider: configuration.providerName)
            }
            throw CloudProviderError.network(description: "Token endpoint HTTP \(response.statusCode)")
        }

        let payload: TokenEndpointPayload
        do {
            payload = try JSONDecoder().decode(TokenEndpointPayload.self, from: data)
        } catch {
            throw CloudProviderError.network(description: "Invalid OAuth token payload: \(error.localizedDescription)")
        }

        let expiresAt = payload.expiresIn.map { now().addingTimeInterval(TimeInterval($0)) }
        return OAuthToken(
            accessToken: payload.accessToken,
            refreshToken: payload.refreshToken ?? fallbackRefreshToken,
            tokenType: payload.tokenType ?? "Bearer",
            expiresAt: expiresAt,
            scope: payload.scope
        )
    }

    private func persistToken(_ token: OAuthToken) throws {
        cachedToken = token
        try keychain.save(token.accessToken, accountID: accountID, field: .accessToken)
        if let refresh = token.refreshToken, !refresh.isEmpty {
            try keychain.save(refresh, accountID: accountID, field: .refreshToken)
        }
    }

    private static func encodeForm(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?")
        let body = fields.map { key, value in
            let encodedKey = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let encodedValue = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(encodedKey)=\(encodedValue)"
        }.joined(separator: "&")
        return Data(body.utf8)
    }
}

private struct TokenEndpointPayload: Decodable {
    let accessToken: String
    let refreshToken: String?
    let tokenType: String?
    let expiresIn: Int?
    let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case scope
    }
}
