import Foundation
import PanMusicCloud
import PanMusicCore

/// Fake `OAuthWebAuthenticator` recording launched authorization URLs for tests.
actor MockOAuthWebAuthenticator: OAuthWebAuthenticator {
    private(set) var launchedURLs: [URL] = []
    private(set) var launchedSchemes: [String] = []
    private let handler: @Sendable (URL, String) async throws -> URL

    init(handler: @escaping @Sendable (URL, String) async throws -> URL) {
        self.handler = handler
    }

    func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        launchedURLs.append(url)
        launchedSchemes.append(callbackScheme)
        return try await handler(url, callbackScheme)
    }
}

/// Captured HTTP request metadata for verifying REST calls in unit tests.
struct RecordedHTTPRequest: Sendable {
    let method: String
    let url: URL
    let headers: [String: String]
    let body: Data?
}

/// Scripted HTTP response returned by `MockOAuthHTTPTransport`.
struct MockHTTPResponse: Sendable {
    let statusCode: Int
    let body: Data
    let headers: [String: String]

    init(statusCode: Int, body: Data = Data(), headers: [String: String] = [:]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }
}

/// Deterministic `OAuthHTTPTransport` fake backed by a closure handler.
actor MockOAuthHTTPTransport: OAuthHTTPTransport {
    typealias Handler = @Sendable (RecordedHTTPRequest) async throws -> MockHTTPResponse

    private(set) var requests: [RecordedHTTPRequest] = []
    private let handler: Handler

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else {
            throw CloudProviderError.unsupportedOperation(description: "Missing request URL")
        }
        let recorded = RecordedHTTPRequest(
            method: request.httpMethod ?? "GET",
            url: url,
            headers: request.allHTTPHeaderFields ?? [:],
            body: request.httpBody
        )
        requests.append(recorded)
        let scripted = try await handler(recorded)
        guard let response = HTTPURLResponse(
            url: url,
            statusCode: scripted.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: scripted.headers
        ) else {
            throw CloudProviderError.network(description: "Failed to build mock HTTPURLResponse")
        }
        return (scripted.body, response)
    }
}

/// Shared test helpers for building mock OAuth sessions.
enum OAuthTestFixtures {
    static func makeSessionManager(
        provider: String,
        accountID: UUID = UUID(),
        token: OAuthToken = OAuthToken(
            accessToken: "initial-access",
            refreshToken: "initial-refresh",
            expiresAt: Date().addingTimeInterval(3600)
        ),
        transport: any OAuthHTTPTransport
    ) async throws -> OAuthSessionManager {
        let redirectURL = try XCTUnwrapURL("panmusic://oauth/callback")
        let config: OAuthProviderConfiguration
        switch provider {
        case "GoogleDrive":
            config = .googleDrive(clientID: "gd-client", redirectURI: redirectURL)
        case "OneDrive":
            config = .oneDrive(clientID: "od-client", redirectURI: redirectURL)
        default:
            config = .dropbox(clientID: "db-client", redirectURI: redirectURL)
        }
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let manager = OAuthSessionManager(
            accountID: accountID,
            configuration: config,
            keychain: keychain,
            authenticator: MockOAuthWebAuthenticator { _, _ in redirectURL },
            transport: transport
        )
        try await manager.storeToken(token)
        return manager
    }

    static func XCTUnwrapURL(_ string: String) throws -> URL {
        guard let url = URL(string: string) else {
            throw CloudProviderError.unsupportedOperation(description: "Invalid test URL: \(string)")
        }
        return url
    }

    static func jsonData(_ object: Any) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [])
    }

    static func parseForm(_ data: Data?) -> [String: String] {
        guard let data, let body = String(data: data, encoding: .utf8) else { return [:] }
        var result: [String: String] = [:]
        for pair in body.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2 {
                let key = parts[0].removingPercentEncoding ?? parts[0]
                let value = parts[1].removingPercentEncoding ?? parts[1]
                result[key] = value
            }
        }
        return result
    }
}
