import Foundation
import OtokuraCloud
import OtokuraCore

/// Built-in public OAuth2 PKCE credentials bundled via `Info.plist` / `.xcconfig`.
public struct OAuthBuiltInCredential: Equatable, Hashable, Sendable {
    public var clientID: String
    public var redirectURI: String
    public var tenant: String

    public init(clientID: String, redirectURI: String, tenant: String = "common") {
        self.clientID = clientID
        self.redirectURI = redirectURI
        self.tenant = tenant
    }
}

/// Resolves optional built-in OAuth2 PKCE client IDs packaged with the app.
///
/// When a provider has a built-in client ID configured, the UI offers one-tap
/// browser sign-in without requiring users to manually enter developer IDs.
public struct OAuthBuiltInConfig: Equatable, Hashable, Sendable {
    public var googleDrive: OAuthBuiltInCredential?
    public var oneDrive: OAuthBuiltInCredential?
    public var dropbox: OAuthBuiltInCredential?

    public static let empty = OAuthBuiltInConfig()

    public init(
        googleDrive: OAuthBuiltInCredential? = nil,
        oneDrive: OAuthBuiltInCredential? = nil,
        dropbox: OAuthBuiltInCredential? = nil
    ) {
        self.googleDrive = googleDrive
        self.oneDrive = oneDrive
        self.dropbox = dropbox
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

        let google = parseGoogleDrive(from: table)
        let oneDrive = parseOneDrive(from: table)
        let dropbox = parseDropbox(from: table)
        return OAuthBuiltInConfig(googleDrive: google, oneDrive: oneDrive, dropbox: dropbox)
    }

    /// Returns the built-in credential for `providerType`, if configured.
    public func credential(for providerType: CloudProviderType) -> OAuthBuiltInCredential? {
        switch providerType {
        case .googleDrive: googleDrive
        case .oneDrive: oneDrive
        case .dropbox: dropbox
        case .localFiles, .webDAV, .smb: nil
        }
    }

    private static func parseGoogleDrive(from table: [String: Any]) -> OAuthBuiltInCredential? {
        guard let clientID = sanitized(table["GoogleDriveClientID"] as? String) else {
            return nil
        }
        let explicitScheme = sanitized(table["GoogleReversedClientID"] as? String)
        let derivedScheme = OAuthProviderConfiguration.googleReversedClientScheme(from: clientID)
        let redirectURI: String
        if let scheme = explicitScheme ?? derivedScheme {
            redirectURI = "\(scheme):/oauth2redirect"
        } else {
            redirectURI = CloudProviderFactory.defaultOAuthRedirectString
        }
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

    private static func parseDropbox(from table: [String: Any]) -> OAuthBuiltInCredential? {
        guard let clientID = sanitized(table["DropboxClientID"] as? String) else {
            return nil
        }
        return OAuthBuiltInCredential(
            clientID: clientID,
            redirectURI: CloudProviderFactory.defaultOAuthRedirectString)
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
