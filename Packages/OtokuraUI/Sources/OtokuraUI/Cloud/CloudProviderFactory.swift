import Foundation
import OtokuraCloud
import OtokuraCore

/// User-facing mountable storage source catalog shown in the Cloud tab.
public enum CloudMountKind: String, CaseIterable, Identifiable, Sendable {
    case googleDrive
    case oneDrive
    case dropbox
    case baiduNetdisk
    case aliyunDrive
    case openListWebDAV
    case smb
    case webDAV
    case localFiles

    public var id: String { rawValue }

    /// Corresponding core provider type.
    public var providerType: CloudProviderType {
        switch self {
        case .googleDrive: .googleDrive
        case .oneDrive: .oneDrive
        case .dropbox: .dropbox
        case .baiduNetdisk: .baiduNetdisk
        case .aliyunDrive: .aliyunDrive
        case .openListWebDAV, .webDAV: .webDAV
        case .smb: .smb
        case .localFiles: .localFiles
        }
    }

    /// Localized title displayed in the picker and setup sheet.
    public var displayName: String {
        switch self {
        case .googleDrive: "Google Drive"
        case .oneDrive: "OneDrive"
        case .dropbox: "Dropbox"
        case .baiduNetdisk: "百度网盘"
        case .aliyunDrive: "阿里云盘"
        case .openListWebDAV: "OpenList / AList（夸克等）"
        case .smb: "SMB / NAS"
        case .webDAV: "WebDAV"
        case .localFiles: "本地文件夹"
        }
    }

    /// Short description shown below each storage option.
    public var subtitle: String {
        switch self {
        case .googleDrive: "OAuth2 PKCE 授权挂载 Google 云端硬盘"
        case .oneDrive: "Microsoft Graph API 授权挂载 OneDrive"
        case .dropbox: "Dropbox API v2 授权挂载云端曲库"
        case .baiduNetdisk: "百度开放平台 xpan API（支持个人开发者与 Range 串流）"
        case .aliyunDrive: "阿里云盘官方 OpenAPI PKCE（需开放平台凭证或代理）"
        case .openListWebDAV: "通过 WebDAV 聚合挂载夸克网盘、115、天翼与阿里云盘"
        case .smb: "支持局域网 Bonjour 自动发现与 SMBv2/v3"
        case .webDAV: "挂载 Nextcloud / 坚果云 / 自建 HTTPS WebDAV"
        case .localFiles: "挂载 App 文稿目录或 Files 外部音乐目录"
        }
    }

    /// SF Symbol icon name.
    public var systemImage: String {
        if self == .openListWebDAV { return "square.stack.3d.up.fill" }
        return providerType.systemImage
    }

    /// Whether the provider uses browser OAuth2 authentication.
    public var isOAuth: Bool {
        switch self {
        case .googleDrive, .oneDrive, .dropbox, .baiduNetdisk, .aliyunDrive: true
        case .openListWebDAV, .smb, .webDAV, .localFiles: false
        }
    }

    /// Cloud-drive choices grouped separately from LAN/relay/local storage.
    public static var cloudDrives: [CloudMountKind] {
        [.googleDrive, .oneDrive, .dropbox, .baiduNetdisk, .aliyunDrive]
    }

    /// Relay, LAN, and local storage choices.
    public static var networkAndLocal: [CloudMountKind] {
        [.openListWebDAV, .smb, .webDAV, .localFiles]
    }
}

public extension CloudProviderType {
    /// Human-readable short label for badges and account strips.
    var displayTitle: String {
        switch self {
        case .localFiles: "本地"
        case .webDAV: "WebDAV"
        case .smb: "SMB"
        case .googleDrive: "Google Drive"
        case .oneDrive: "OneDrive"
        case .dropbox: "Dropbox"
        case .baiduNetdisk: "百度网盘"
        case .aliyunDrive: "阿里云盘"
        }
    }

    /// SF Symbol representing this storage backend.
    var systemImage: String {
        switch self {
        case .localFiles: "folder.fill"
        case .webDAV: "globe"
        case .smb: "server.rack"
        case .googleDrive: "externaldrive.badge.icloud"
        case .oneDrive: "cloud.fill"
        case .dropbox: "shippingbox.fill"
        case .baiduNetdisk: "cloud.circle.fill"
        case .aliyunDrive: "externaldrive.fill.badge.icloud"
        }
    }
}

/// Request parameters for interactive OAuth2 mounting.
public struct OAuthMountRequest: Sendable {
    public var account: CloudAccount
    public var redirectURI: URL
    public var tenant: String
    public var tokenEndpoint: URL?
    public var clientSecret: String?

    public init(
        account: CloudAccount,
        redirectURI: URL,
        tenant: String = "common",
        tokenEndpoint: URL? = nil,
        clientSecret: String? = nil
    ) {
        self.account = account
        self.redirectURI = redirectURI
        self.tenant = tenant
        self.tokenEndpoint = tokenEndpoint
        self.clientSecret = clientSecret
    }
}

/// Abstracts OAuth2 authorization and provider construction for testability.
public protocol CloudOAuthConnecting: Sendable {
    /// Runs interactive OAuth login, tests connectivity, and returns a mounted provider.
    func connect(request: OAuthMountRequest, keychain: KeychainStore) async throws -> any CloudProviderProtocol

    /// Reconstructs an already-authorized OAuth provider from Keychain tokens.
    func restore(account: CloudAccount, redirectURI: URL, keychain: KeychainStore) -> (any CloudProviderProtocol)?
}

/// Production `CloudOAuthConnecting` backed by `OAuthSessionManager`.
public struct DefaultCloudOAuthConnector: CloudOAuthConnecting {
    public init() {}

    public func connect(
        request: OAuthMountRequest,
        keychain: KeychainStore
    ) async throws -> any CloudProviderProtocol {
        guard let clientID = request.account.clientID, !clientID.isEmpty else {
            throw CloudProviderError.unsupportedOperation(description: "请填写 OAuth Client ID")
        }
        let configuration = try Self.makeConfiguration(
            providerType: request.account.providerType,
            clientID: clientID,
            clientSecret: request.clientSecret,
            redirectURI: request.redirectURI,
            tenant: request.tenant,
            tokenEndpoint: request.tokenEndpoint)
        let sessionManager = OAuthSessionManager(
            accountID: request.account.id,
            configuration: configuration,
            keychain: keychain)
        _ = try await sessionManager.authorize()
        let provider = try Self.makeProvider(account: request.account, sessionManager: sessionManager)
        try await provider.testConnection()
        return provider
    }

    public func restore(
        account: CloudAccount,
        redirectURI: URL,
        keychain: KeychainStore
    ) -> (any CloudProviderProtocol)? {
        guard let clientID = account.clientID, !clientID.isEmpty,
              let config = try? Self.makeConfiguration(
                  providerType: account.providerType,
                  clientID: clientID,
                  clientSecret: try? keychain.read(accountID: account.id, field: .clientSecret),
                  redirectURI: redirectURI,
                  tenant: "common",
                  tokenEndpoint: account.serverURL) else {
            return nil
        }
        let sessionManager = OAuthSessionManager(
            accountID: account.id,
            configuration: config,
            keychain: keychain)
        return try? Self.makeProvider(account: account, sessionManager: sessionManager)
    }

    static func makeConfiguration(
        providerType: CloudProviderType,
        clientID: String,
        clientSecret: String? = nil,
        redirectURI: URL,
        tenant: String,
        tokenEndpoint: URL? = nil
    ) throws -> OAuthProviderConfiguration {
        switch providerType {
        case .googleDrive:
            return .googleDrive(clientID: clientID, redirectURI: redirectURI)
        case .oneDrive:
            let effectiveTenant = tenant.trimmingCharacters(in: .whitespacesAndNewlines)
            return .oneDrive(
                clientID: clientID,
                redirectURI: redirectURI,
                tenant: effectiveTenant.isEmpty ? "common" : effectiveTenant)
        case .dropbox:
            return .dropbox(clientID: clientID, redirectURI: redirectURI)
        case .baiduNetdisk:
            return .baiduNetdisk(
                clientID: clientID,
                clientSecret: clientSecret,
                redirectURI: redirectURI,
                tokenEndpoint: tokenEndpoint)
        case .aliyunDrive:
            return .aliyunDrive(
                clientID: clientID,
                clientSecret: clientSecret,
                redirectURI: redirectURI,
                tokenEndpoint: tokenEndpoint)
        case .localFiles, .webDAV, .smb:
            throw CloudProviderError.unsupportedOperation(
                description: "\(providerType.displayTitle) 不使用 OAuth 认证")
        }
    }

    private static func makeProvider(
        account: CloudAccount,
        sessionManager: OAuthSessionManager
    ) throws -> any CloudProviderProtocol {
        switch account.providerType {
        case .googleDrive:
            return GoogleDriveProvider(account: account, sessionManager: sessionManager)
        case .oneDrive:
            return OneDriveProvider(account: account, sessionManager: sessionManager)
        case .dropbox:
            return DropboxProvider(account: account, sessionManager: sessionManager)
        case .baiduNetdisk:
            return BaiduNetdiskProvider(account: account, sessionManager: sessionManager)
        case .aliyunDrive:
            return AliyunDriveProvider(account: account, sessionManager: sessionManager)
        case .localFiles, .webDAV, .smb:
            throw CloudProviderError.unsupportedOperation(description: "Unsupported OAuth provider")
        }
    }
}

/// Abstracts `SMBProvider` creation so unit tests can mock SMB mounts without network I/O.
public protocol SMBProviderBuilding: Sendable {
    func makeProvider(account: CloudAccount, configuration: SMBConfiguration) throws -> any CloudProviderProtocol
    func restoreProvider(account: CloudAccount, keychain: KeychainStore) throws -> any CloudProviderProtocol
}

/// Production `SMBProviderBuilding` backed by `SMBProvider` / `AMSMB2`.
public struct DefaultSMBProviderBuilder: SMBProviderBuilding {
    public init() {}

    public func makeProvider(
        account: CloudAccount,
        configuration: SMBConfiguration
    ) throws -> any CloudProviderProtocol {
        try SMBProvider(account: account, configuration: configuration)
    }

    public func restoreProvider(account: CloudAccount, keychain: KeychainStore) throws -> any CloudProviderProtocol {
        try SMBProvider(account: account, keychain: keychain)
    }
}

/// Rehydrates persisted `CloudAccount` records back into live `CloudProviderProtocol` instances.
public enum CloudProviderFactory {
    /// Default custom URL scheme callback matching `Info.plist` (`otokura://`).
    public static let defaultOAuthRedirectString = "otokura://oauth/callback"

    public static var defaultOAuthRedirectURL: URL {
        URL(string: defaultOAuthRedirectString) ?? URL(fileURLWithPath: "/")
    }

    /// Default App Support file storing security-scoped local directory bookmarks.
    public static func defaultBookmarkStore() -> DirectoryBookmarkStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = support.appendingPathComponent("Otokura", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return DirectoryBookmarkStore(fileURL: directory.appendingPathComponent("bookmarks.json"))
    }

    /// Rebuilds a runtime provider instance for a persisted account row, or `nil` if unrecoverable.
    public static func restoreProvider(
        for account: CloudAccount,
        keychain: KeychainStore,
        oauthConnector: any CloudOAuthConnecting,
        smbBuilder: any SMBProviderBuilding,
        bookmarkStore: DirectoryBookmarkStore
    ) async -> (any CloudProviderProtocol)? {
        switch account.providerType {
        case .webDAV:
            guard let baseURL = account.serverURL else { return nil }
            let password = (try? keychain.read(accountID: account.id, field: .password)) ?? ""
            let config = WebDAVConfiguration(
                baseURL: baseURL,
                username: account.username ?? "",
                password: password)
            return WebDAVProvider(account: account, configuration: config)
        case .smb:
            return try? smbBuilder.restoreProvider(account: account, keychain: keychain)
        case .googleDrive, .oneDrive, .dropbox, .baiduNetdisk, .aliyunDrive:
            let redirectURL = resolvedRedirectURL(for: account)
            return oauthConnector.restore(
                account: account,
                redirectURI: redirectURL,
                keychain: keychain)
        case .localFiles:
            let helper = LocalFilesProvider(account: account, baseURL: account.serverURL, bookmarkStore: bookmarkStore)
            let bookmarked = try? await helper.resolveBookmark(name: account.id.uuidString)
            let rootURL = bookmarked ?? account.serverURL
            return LocalFilesProvider(account: account, baseURL: rootURL, bookmarkStore: bookmarkStore)
        }
    }

    private static func resolvedRedirectURL(for account: CloudAccount) -> URL {
        if account.providerType == .googleDrive,
           let clientID = account.clientID,
           let googleURL = OAuthProviderConfiguration.googleDefaultRedirectURI(forClientID: clientID) {
            return googleURL
        }
        return defaultOAuthRedirectURL
    }
}
