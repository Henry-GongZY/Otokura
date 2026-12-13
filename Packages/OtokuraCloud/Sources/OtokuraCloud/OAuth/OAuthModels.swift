import CryptoKit
import Foundation
import Security

/// RFC 7636 PKCE verifier and S256 challenge pair.
public struct PKCEChallenge: Equatable, Hashable, Sendable {
    /// Cryptographically random high-entropy verifier string (43–128 URL-safe characters).
    public let codeVerifier: String
    /// `BASE64URL(SHA256(ASCII(codeVerifier)))` sent in the authorization URL.
    public let codeChallenge: String
    /// Challenge method (`"S256"`).
    public let method: String

    /// Generates a fresh PKCE verifier/challenge pair using `byteCount` random bytes (default 32 -> 43 chars).
    public static func generate(byteCount: Int = 32) -> PKCEChallenge {
        let clampedCount = min(max(byteCount, 32), 96)
        var bytes = [UInt8](repeating: 0, count: clampedCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, clampedCount, &bytes)
        if status != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for index in 0..<clampedCount {
                bytes[index] = UInt8.random(in: 0...255, using: &generator)
            }
        }
        let verifier = base64URLEncode(Data(bytes))
        return challenge(forVerifier: verifier)
    }

    /// Computes the deterministic S256 PKCE challenge for an explicit `verifier`.
    public static func challenge(forVerifier verifier: String) -> PKCEChallenge {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let encodedChallenge = base64URLEncode(Data(digest))
        return PKCEChallenge(
            codeVerifier: verifier,
            codeChallenge: encodedChallenge,
            method: "S256"
        )
    }

    /// Generates a URL-safe random `state` token for CSRF protection.
    public static func generateState(byteCount: Int = 24) -> String {
        generate(byteCount: max(byteCount, 32)).codeVerifier
    }

    /// Encodes `data` as unpadded Base64URL per RFC 7636 Appendix A.
    public static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Body encoding used by an OAuth2 token endpoint.
public enum OAuthTokenRequestFormat: String, Codable, Hashable, Sendable {
    case formURLEncoded
    case json
}

/// OAuth2 endpoint and client settings for one cloud storage provider.
public struct OAuthProviderConfiguration: Codable, Hashable, Sendable {
    /// Human-readable provider identifier surfaced in errors (e.g. `"GoogleDrive"`).
    public var providerName: String
    public var clientID: String
    /// Optional client secret; public PKCE mobile clients leave this `nil`.
    public var clientSecret: String?
    public var authorizationEndpoint: URL
    public var tokenEndpoint: URL
    public var redirectURI: URL
    public var scopes: [String]
    /// Separator used when joining `scopes` in the authorization URL (`" "` by default, `","` for Aliyun Drive).
    public var scopeSeparator: String
    /// When `true`, uses OAuth2 Implicit Grant (`response_type=token`) so mobile apps without a backend
    /// can sign in to providers that do not support PKCE without a client secret (e.g. Baidu Netdisk).
    public var usesImplicitGrant: Bool
    /// Encoding format for token exchange/refresh requests (`.json` for Aliyun Drive OpenAPI).
    public var tokenRequestFormat: OAuthTokenRequestFormat
    /// Additional query parameters appended to the authorization URL (e.g. `access_type=offline`).
    public var extraAuthorizationParameters: [String: String]

    public init(
        providerName: String,
        clientID: String,
        clientSecret: String? = nil,
        authorizationEndpoint: URL,
        tokenEndpoint: URL,
        redirectURI: URL,
        scopes: [String],
        scopeSeparator: String = " ",
        usesImplicitGrant: Bool = false,
        tokenRequestFormat: OAuthTokenRequestFormat = .formURLEncoded,
        extraAuthorizationParameters: [String: String] = [:]
    ) {
        self.providerName = providerName
        self.clientID = clientID
        self.clientSecret = clientSecret
        self.authorizationEndpoint = authorizationEndpoint
        self.tokenEndpoint = tokenEndpoint
        self.redirectURI = redirectURI
        self.scopes = scopes
        self.scopeSeparator = scopeSeparator
        self.usesImplicitGrant = usesImplicitGrant
        self.tokenRequestFormat = tokenRequestFormat
        self.extraAuthorizationParameters = extraAuthorizationParameters
    }

    /// Standard Google Drive OAuth2 PKCE configuration (read-only scope by default for safer review).
    public static func googleDrive(
        clientID: String,
        redirectURI: URL,
        scopes: [String] = ["https://www.googleapis.com/auth/drive.readonly"]
    ) -> OAuthProviderConfiguration {
        guard let authURL = URL(string: "https://accounts.google.com/o/oauth2/v2/auth"),
              let tokenURL = URL(string: "https://oauth2.googleapis.com/token") else {
            preconditionFailure("Invalid static Google OAuth endpoints")
        }
        return OAuthProviderConfiguration(
            providerName: "GoogleDrive",
            clientID: clientID,
            authorizationEndpoint: authURL,
            tokenEndpoint: tokenURL,
            redirectURI: redirectURI,
            scopes: scopes,
            extraAuthorizationParameters: [
                "access_type": "offline",
                "prompt": "consent",
            ]
        )
    }

    /// Derives the Google iOS reversed client ID scheme from a standard `.apps.googleusercontent.com` ID.
    public static func googleReversedClientScheme(from clientID: String) -> String? {
        let trimmed = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = ".apps.googleusercontent.com"
        guard trimmed.lowercased().hasSuffix(suffix) else { return nil }
        let prefix = String(trimmed.dropLast(suffix.count))
        guard !prefix.isEmpty else { return nil }
        return "com.googleusercontent.apps.\(prefix)"
    }

    /// Builds Google's standard iOS redirect URI (`com.googleusercontent.apps.<id>:/oauth2redirect`).
    public static func googleDefaultRedirectURI(forClientID clientID: String) -> URL? {
        guard let scheme = googleReversedClientScheme(from: clientID) else { return nil }
        return URL(string: "\(scheme):/oauth2redirect")
    }

    /// Standard Microsoft OneDrive (Graph API) OAuth2 PKCE configuration.
    public static func oneDrive(
        clientID: String,
        redirectURI: URL,
        tenant: String = "common",
        scopes: [String] = ["Files.Read", "offline_access", "User.Read"]
    ) -> OAuthProviderConfiguration {
        let base = "https://login.microsoftonline.com/\(tenant)/oauth2/v2.0"
        guard let authURL = URL(string: "\(base)/authorize"),
              let tokenURL = URL(string: "\(base)/token") else {
            preconditionFailure("Invalid Microsoft OAuth tenant: \(tenant)")
        }
        return OAuthProviderConfiguration(
            providerName: "OneDrive",
            clientID: clientID,
            authorizationEndpoint: authURL,
            tokenEndpoint: tokenURL,
            redirectURI: redirectURI,
            scopes: scopes
        )
    }

    /// Standard Dropbox OAuth2 PKCE configuration (offline access for refresh tokens).
    public static func dropbox(
        clientID: String,
        redirectURI: URL,
        scopes: [String] = [
            "account_info.read",
            "files.metadata.read",
            "files.content.read",
        ]
    ) -> OAuthProviderConfiguration {
        guard let authURL = URL(string: "https://www.dropbox.com/oauth2/authorize"),
              let tokenURL = URL(string: "https://api.dropboxapi.com/oauth2/token") else {
            preconditionFailure("Invalid static Dropbox OAuth endpoints")
        }
        return OAuthProviderConfiguration(
            providerName: "Dropbox",
            clientID: clientID,
            authorizationEndpoint: authURL,
            tokenEndpoint: tokenURL,
            redirectURI: redirectURI,
            scopes: scopes,
            extraAuthorizationParameters: [
                "token_access_type": "offline",
            ]
        )
    }

    /// Official Baidu Netdisk (`pan.baidu.com/union`) OAuth2 configuration.
    ///
    /// Uses Implicit Grant (`response_type=token`) automatically when neither `clientSecret` nor a
    /// custom `tokenEndpoint` proxy is provided, so pure iOS builds work with only `AppKey` (`clientID`).
    public static func baiduNetdisk(
        clientID: String,
        clientSecret: String? = nil,
        redirectURI: URL,
        tokenEndpoint: URL? = nil,
        scopes: [String] = ["basic", "netdisk"]
    ) -> OAuthProviderConfiguration {
        guard let authURL = URL(string: "https://openapi.baidu.com/oauth/2.0/authorize"),
              let defaultTokenURL = URL(string: "https://openapi.baidu.com/oauth/2.0/token") else {
            preconditionFailure("Invalid static Baidu OAuth endpoints")
        }
        let hasSecret = !(clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let usesImplicit = !hasSecret && tokenEndpoint == nil
        return OAuthProviderConfiguration(
            providerName: "BaiduNetdisk",
            clientID: clientID,
            clientSecret: hasSecret ? clientSecret : nil,
            authorizationEndpoint: authURL,
            tokenEndpoint: tokenEndpoint ?? defaultTokenURL,
            redirectURI: redirectURI,
            scopes: scopes,
            usesImplicitGrant: usesImplicit,
            extraAuthorizationParameters: [
                "display": "mobile",
            ]
        )
    }

    /// Official Aliyun Drive OpenAPI (`openapi.alipan.com`) OAuth2 PKCE configuration.
    ///
    /// Supports either direct PKCE against `openapi.alipan.com` or an optional custom `tokenEndpoint`
    /// proxy when using an enterprise or third-party OAuth relay.
    public static func aliyunDrive(
        clientID: String,
        clientSecret: String? = nil,
        redirectURI: URL,
        tokenEndpoint: URL? = nil,
        scopes: [String] = ["user:base", "file:all:read"]
    ) -> OAuthProviderConfiguration {
        guard let authURL = URL(string: "https://openapi.alipan.com/oauth/authorize"),
              let defaultTokenURL = URL(string: "https://openapi.alipan.com/oauth/access_token") else {
            preconditionFailure("Invalid static Aliyun Drive OAuth endpoints")
        }
        let hasSecret = !(clientSecret?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        return OAuthProviderConfiguration(
            providerName: "AliyunDrive",
            clientID: clientID,
            clientSecret: hasSecret ? clientSecret : nil,
            authorizationEndpoint: authURL,
            tokenEndpoint: tokenEndpoint ?? defaultTokenURL,
            redirectURI: redirectURI,
            scopes: scopes,
            scopeSeparator: ",",
            tokenRequestFormat: .json
        )
    }
}

/// OAuth2 bearer token payload returned by a token endpoint.
public struct OAuthToken: Codable, Equatable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var tokenType: String
    public var expiresAt: Date?
    public var scope: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        tokenType: String = "Bearer",
        expiresAt: Date? = nil,
        scope: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = tokenType
        self.expiresAt = expiresAt
        self.scope = scope
    }

    /// Returns `true` when `expiresAt` is set and falls within `leeway` seconds of `now`.
    public func isExpired(at now: Date = Date(), leeway: TimeInterval = 60) -> Bool {
        guard let expiresAt else { return false }
        return now.addingTimeInterval(leeway) >= expiresAt
    }
}
