import Foundation
import OtokuraCloud
import OtokuraCore

/// Built-in public OAuth2 credentials bundled via `Info.plist` / `.xcconfig`.
public struct OAuthBuiltInCredential: Equatable, Hashable, Sendable {
    public var clientID: String
    public var redirectURI: String
    public var tenant: String
    public var tokenEndpoint: String?

    public init(
        clientID: String,
        redirectURI: String,
        tenant: String = "common",
        tokenEndpoint: String? = nil
    ) {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.tenant = tenant
        self.tokenEndpoint = tokenEndpoint
    }
}

/// Resolves optional built-in OAuth2 client IDs packaged with the app.
public struct OAuthBuiltInConfig: Equatable, Hashable, Sendable {
    public var googleDrive: OAuthBuiltInCredential?
    public var oneDrive: OAuthBuiltInCredential?
    public var dropbox: OAuthBuiltInCredential?
    public var baiduNetdisk: OAuthBuiltInCredential?
    public var aliyunDrive: OAuthBuiltInCredential?

    public static let empty = OAuthBuiltInConfig()

    public init(
        googleDrive: OAuthBuiltInCredential? = nil,
        oneDrive: OAuthBuiltInCredential? = nil,
        dropbox: OAuthBuiltInCredential? = nil,
        baiduNetdisk: OAuthBuiltInCredential? = nil,
        aliyunDrive: OAuthBuiltInCredential? = nil
    ) {
        self.googleDrive = googleDrive
        self.oneDrive = oneDrive
        self.dropbox = dropbox
        self.baiduNetdisk = baiduNetdisk
        self.aliyunDrive = aliyunDrive
    }

    /// Reads built-in OAuth client IDs from `bundle`'s `OtokuraOAuthConfig` dictionary.
    public static func fromBundle(_ bundle: Bundle = .main) -> OAuthBuiltInConfig {
        fromInfoDictionary(bundle.infoDictionary ?? [:])
    }

    /// Parses `OtokuraOAuthConfig` from a raw `Info.plist` dictionary.
    public static func fromInfoDictionary(_ info: [String: Any]) -> OAuthBuiltInConfig {
        guard let table = info["OtokuraOAuthConfig"] as? [String: Any] else {
            return .empty
        }
        return OAuthBuiltInConfig(
            googleDrive: parseGoogleDrive(from: table),
            oneDrive: parseOneDrive(from: table),
            dropbox: parseSimple(clientKey: "DropboxClientID", tokenKey: nil, from: table),
            baiduNetdisk: parseSimple(clientKey: "BaiduClientID", tokenKey: "BaiduTokenEndpoint", from: table),
            aliyunDrive: parseSimple(clientKey: "AliyunClientID", tokenKey: "AliyunTokenEndpoint", from: table)
        )
    }

    /// Returns the built-in credential for `providerType`, if configured.
    public func credential(for providerType: CloudProviderType) -> OAuthBuiltInCredential? {
        switch providerType {
        case .googleDrive: googleDrive
        case .oneDrive: oneDrive
        case .dropbox: dropbox
        case .baiduNetdisk: baiduNetdisk
        case .aliyunDrive: aliyunDrive
        case .localFiles, .webDAV, .smb: nil
        }
    }

    private static func parseGoogleDrive(from table: [String: Any]) -> OAuthBuiltInCredential? {
        guard let clientID = sanitized(table["GoogleDriveClientID"] as? String) else {
            return nil
        }
        let explicitScheme = sanitized(table["GoogleReversedClientID"] as? String)
        let derivedScheme = OAuthProviderConfiguration.googleReversedClientScheme(from: clientID)
        let redirectURI = (explicitScheme ?? derivedScheme).map { "\($0):/oauth2redirect" }
            ?? CloudProviderFactory.defaultOAuthRedirectString
        return OAuthBuiltInCredential(clientID: clientID, redirectURI: redirectURI)
    }

    private static func parseOneDrive(from table: [String: Any]) -> OAuthBuiltInCredential? {
        guard let clientID = sanitized(table["OneDriveClientID"] as? String) else {
            return nil
        }
        let tenant = sanitized(table["OneDriveTenant"] as? String) ?? "common"
        return OAuthBuiltInCredential(
            clientID: clientID,
            redirectURI: CloudProviderFactory.defaultOAuthRedirectString,
            tenant: tenant)
    }

    private static func parseSimple(
        clientKey: String,
        tokenKey: String?,
        from table: [String: Any]
    ) -> OAuthBuiltInCredential? {
        guard let clientID = sanitized(table[clientKey] as? String) else {
            return nil
        }
        let tokenEndpoint = tokenKey.flatMap { sanitized(table[$0] as? String) }
        return OAuthBuiltInCredential(
            clientID: clientID,
            redirectURI: CloudProviderFactory.defaultOAuthRedirectString,
            tokenEndpoint: tokenEndpoint)
    }

    private static func sanitized(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("$("),
              !trimmed.hasSuffix(".unconfigured") else {
            return nil
        }
        return trimmed
    }
}
