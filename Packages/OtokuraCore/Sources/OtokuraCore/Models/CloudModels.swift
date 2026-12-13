import Foundation

/// Supported remote storage provider kinds.
public enum CloudProviderType: String, Codable, CaseIterable, Hashable, Sendable {
    case localFiles
    case webDAV
    case smb
    case googleDrive
    case oneDrive
    case dropbox
    case baiduNetdisk
    case aliyunDrive
}

/// A configured storage mount. Secrets never live here; they are resolved
/// through the Keychain by the cloud layer at request time.
public struct CloudAccount: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var providerType: CloudProviderType
    /// User-facing mount name.
    public var displayName: String
    /// Remote endpoint (WebDAV base URL, SMB share descriptor, ...).
    public var serverURL: URL?
    public var username: String?
    /// OAuth client identifier; secrets are kept in the Keychain, never here.
    public var clientID: String?
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        providerType: CloudProviderType,
        displayName: String,
        serverURL: URL? = nil,
        username: String? = nil,
        clientID: String? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.providerType = providerType
        self.displayName = displayName
        self.serverURL = serverURL
        self.username = username
        self.clientID = clientID
        self.createdAt = createdAt
    }
}

/// One entry of a remote directory listing.
public struct CloudItem: Identifiable, Codable, Hashable, Sendable {
    /// Provider-stable identifier (normally the normalized remote path).
    public var id: String
    public var accountID: UUID
    public var name: String
    /// Normalized remote path, rooted at the mount point (e.g. "/Music/a.mp3").
    public var path: String
    public var isDirectory: Bool
    /// `nil` for directories or providers that omit sizes in listings.
    public var fileSizeBytes: Int64?
    public var modifiedAt: Date?
    public var fileExtension: String?

    public init(
        id: String,
        accountID: UUID,
        name: String,
        path: String,
        isDirectory: Bool,
        fileSizeBytes: Int64? = nil,
        modifiedAt: Date? = nil,
        fileExtension: String? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.name = name
        self.path = path
        self.isDirectory = isDirectory
        self.fileSizeBytes = fileSizeBytes
        self.modifiedAt = modifiedAt
        self.fileExtension = fileExtension
    }
}

/// Size/timestamp/range-support metadata for a remote item, used by the
/// streaming proxy to answer Range requests without downloading everything.
public struct CloudFileInfo: Codable, Hashable, Sendable {
    public var path: String
    public var sizeBytes: Int64
    public var modificationDate: Date?
    /// Whether the backend honors byte-range reads for this item.
    public var supportsByteRanges: Bool

    public init(
        path: String,
        sizeBytes: Int64,
        modificationDate: Date? = nil,
        supportsByteRanges: Bool
    ) {
        self.path = path
        self.sizeBytes = sizeBytes
        self.modificationDate = modificationDate
        self.supportsByteRanges = supportsByteRanges
    }
}

/// Errors surfaced by cloud provider implementations.
public enum CloudProviderError: Error, Hashable, Sendable {
    case notFound(path: String)
    case unauthorized(provider: String)
    case network(description: String)
    case rangeNotSatisfiable(path: String, sizeBytes: Int64)
    case unsupportedOperation(description: String)
    case timedOut
    case cancelled
}
