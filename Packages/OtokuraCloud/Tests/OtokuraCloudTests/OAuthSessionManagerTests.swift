import Foundation
import OtokuraCore
import XCTest
@testable import OtokuraCloud

final class OAuthSessionManagerTests: XCTestCase {
    private let redirectURI = URL(string: "otokura://oauth/callback")

    func testPKCEChallengeMatchesRFC7636Vector() {
        // RFC 7636 Appendix B test vector.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let pkce = PKCEChallenge.challenge(forVerifier: verifier)

        XCTAssertEqual(pkce.method, "S256")
        XCTAssertEqual(pkce.codeVerifier, verifier)
        XCTAssertEqual(pkce.codeChallenge, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")

        let generated = PKCEChallenge.generate()
        XCTAssertGreaterThanOrEqual(generated.codeVerifier.count, 43)
        XCTAssertFalse(generated.codeChallenge.contains("="))
        XCTAssertFalse(generated.codeChallenge.contains("+"))
        XCTAssertFalse(generated.codeChallenge.contains("/"))
    }

    func testAuthorizePKCEFlowExchangesCodeAndPersistsToKeychain() async throws {
        let redirect = try XCTUnwrap(redirectURI)
        let config = OAuthProviderConfiguration.googleDrive(clientID: "client-123", redirectURI: redirect)
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let accountID = UUID()

        let pkce = PKCEChallenge.challenge(forVerifier: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
        let authenticator = MockOAuthWebAuthenticator { url, scheme in
            XCTAssertEqual(scheme, "otokura")
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let query = Dictionary(uniqueKeysWithValues: items.compactMap { item in
                item.value.map { (item.name, $0) }
            })
            XCTAssertEqual(query["code_challenge"], pkce.codeChallenge)
            XCTAssertEqual(query["code_challenge_method"], "S256")
            XCTAssertEqual(query["access_type"], "offline")
            XCTAssertEqual(query["state"], "state-abc")
            return try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback?code=auth-code-99&state=state-abc")
        }

        let transport = MockOAuthHTTPTransport { req in
            let form = OAuthTestFixtures.parseForm(req.body)
            XCTAssertEqual(form["grant_type"], "authorization_code")
            XCTAssertEqual(form["code"], "auth-code-99")
            XCTAssertEqual(form["code_verifier"], pkce.codeVerifier)
            let body = try OAuthTestFixtures.jsonData([
                "access_token": "tok-access-1",
                "refresh_token": "tok-refresh-1",
                "token_type": "Bearer",
                "expires_in": 3600,
            ])
            return MockHTTPResponse(statusCode: 200, body: body)
        }

        let manager = OAuthSessionManager(
            accountID: accountID,
            configuration: config,
            keychain: keychain,
            authenticator: authenticator,
            transport: transport
        )

        let token = try await manager.authorize(pkce: pkce, state: "state-abc")
        XCTAssertEqual(token.accessToken, "tok-access-1")
        XCTAssertEqual(token.refreshToken, "tok-refresh-1")
        XCTAssertEqual(try keychain.read(accountID: accountID, field: .accessToken), "tok-access-1")
        XCTAssertEqual(try keychain.read(accountID: accountID, field: .refreshToken), "tok-refresh-1")
    }

    func testAuthorizeRejectsStateMismatchAndAccessDenied() async throws {
        let redirect = try XCTUnwrap(redirectURI)
        let config = OAuthProviderConfiguration.dropbox(clientID: "db-1", redirectURI: redirect)
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let transport = MockOAuthHTTPTransport { _ in MockHTTPResponse(statusCode: 200) }

        let badStateAuth = MockOAuthWebAuthenticator { _, _ in
            try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback?code=abc&state=wrong")
        }
        let manager = OAuthSessionManager(
            accountID: UUID(),
            configuration: config,
            keychain: keychain,
            authenticator: badStateAuth,
            transport: transport
        )

        do {
            _ = try await manager.authorize(state: "expected")
            XCTFail("Expected unauthorized on state mismatch")
        } catch let error as CloudProviderError {
            XCTAssertEqual(error, .unauthorized(provider: "Dropbox"))
        }

        let deniedAuth = MockOAuthWebAuthenticator { _, _ in
            try OAuthTestFixtures.XCTUnwrapURL("otokura://oauth/callback?error=access_denied")
        }
        let deniedManager = OAuthSessionManager(
            accountID: UUID(),
            configuration: config,
            keychain: keychain,
            authenticator: deniedAuth,
            transport: transport
        )

        do {
            _ = try await deniedManager.authorize(state: "expected")
            XCTFail("Expected cancelled on access_denied")
        } catch let error as CloudProviderError {
            XCTAssertEqual(error, .cancelled)
        }
    }

    func testExpiredTokenAutoRefreshesAndCoalescesConcurrentRefreshes() async throws {
        let redirect = try XCTUnwrap(redirectURI)
        let config = OAuthProviderConfiguration.oneDrive(clientID: "od-1", redirectURI: redirect)
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let accountID = UUID()

        let transport = MockOAuthHTTPTransport { req in
            let form = OAuthTestFixtures.parseForm(req.body)
            XCTAssertEqual(form["grant_type"], "refresh_token")
            XCTAssertEqual(form["refresh_token"], "rt-old")
            try? await Task.sleep(for: .milliseconds(40))
            // Omit refresh_token to verify original refresh token is preserved.
            let body = try OAuthTestFixtures.jsonData([
                "access_token": "at-fresh",
                "expires_in": 3600,
            ])
            return MockHTTPResponse(statusCode: 200, body: body)
        }

        let manager = OAuthSessionManager(
            accountID: accountID,
            configuration: config,
            keychain: keychain,
            authenticator: MockOAuthWebAuthenticator { _, _ in redirect },
            transport: transport
        )
        try await manager.storeToken(OAuthToken(
            accessToken: "at-expired",
            refreshToken: "rt-old",
            expiresAt: Date().addingTimeInterval(-10)
        ))

        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<5 {
                group.addTask { try await manager.validAccessToken() }
            }
            var collected: [String] = []
            for try await tok in group {
                collected.append(tok)
            }
            return collected
        }

        XCTAssertEqual(tokens, Array(repeating: "at-fresh", count: 5))
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 1, "Concurrent refreshes must coalesce into one token request")
        XCTAssertEqual(try keychain.read(accountID: accountID, field: .accessToken), "at-fresh")
        XCTAssertEqual(try keychain.read(accountID: accountID, field: .refreshToken), "rt-old")
    }

    func testAuthorizedDataRetriesOnceAfterHTTP401AndSignOutClearsKeychain() async throws {
        let redirect = try XCTUnwrap(redirectURI)
        let config = OAuthProviderConfiguration.googleDrive(clientID: "gd-1", redirectURI: redirect)
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        let accountID = UUID()

        let transport = MockOAuthHTTPTransport { req in
            if req.url == config.tokenEndpoint {
                let body = try OAuthTestFixtures.jsonData([
                    "access_token": "at-renewed",
                    "refresh_token": "rt-rotated",
                    "expires_in": 3600,
                ])
                return MockHTTPResponse(statusCode: 200, body: body)
            }
            if req.headers["Authorization"] == "Bearer at-stale" {
                return MockHTTPResponse(statusCode: 401)
            }
            XCTAssertEqual(req.headers["Authorization"], "Bearer at-renewed")
            return MockHTTPResponse(statusCode: 200, body: Data("ok".utf8))
        }

        let manager = OAuthSessionManager(
            accountID: accountID,
            configuration: config,
            keychain: keychain,
            authenticator: MockOAuthWebAuthenticator { _, _ in redirect },
            transport: transport
        )
        try await manager.storeToken(OAuthToken(
            accessToken: "at-stale",
            refreshToken: "rt-initial",
            expiresAt: Date().addingTimeInterval(3600)
        ))

        let targetURL = try OAuthTestFixtures.XCTUnwrapURL("https://www.googleapis.com/drive/v3/about")
        let (data, response) = try await manager.authorizedData(for: URLRequest(url: targetURL))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(String(data: data, encoding: .utf8), "ok")
        XCTAssertEqual(try keychain.read(accountID: accountID, field: .refreshToken), "rt-rotated")

        try await manager.signOut()
        XCTAssertNil(try keychain.read(accountID: accountID, field: .accessToken))
        XCTAssertNil(try keychain.read(accountID: accountID, field: .refreshToken))
    }

    func testGoogleReversedSchemeDerivationAndReadOnlyDefaultScopes() throws {
        let clientID = "1234567890-abcdef.apps.googleusercontent.com"
        XCTAssertEqual(
            OAuthProviderConfiguration.googleReversedClientScheme(from: clientID),
            "com.googleusercontent.apps.1234567890-abcdef"
        )
        XCTAssertEqual(
            OAuthProviderConfiguration.googleDefaultRedirectURI(forClientID: clientID)?.absoluteString,
            "com.googleusercontent.apps.1234567890-abcdef:/oauth2redirect"
        )
        XCTAssertNil(OAuthProviderConfiguration.googleReversedClientScheme(from: "custom-non-google-id"))

        let redirect = try XCTUnwrap(redirectURI)
        XCTAssertEqual(
            OAuthProviderConfiguration.googleDrive(clientID: clientID, redirectURI: redirect).scopes,
            ["https://www.googleapis.com/auth/drive.readonly"]
        )
        XCTAssertEqual(
            OAuthProviderConfiguration.oneDrive(clientID: "od", redirectURI: redirect).scopes,
            ["Files.Read", "offline_access", "User.Read"]
        )
        XCTAssertEqual(
            OAuthProviderConfiguration.dropbox(clientID: "db", redirectURI: redirect).scopes,
            ["account_info.read", "files.metadata.read", "files.content.read"]
        )
    }
}
