import Foundation
import PanMusicCore

/// Connection settings for an SMB v2/v3 network share mount.
public struct SMBConfiguration: Codable, Hashable, Sendable {
    /// Hostname or IP address of the SMB server (e.g. `nas.local` or `192.168.1.10`).
    public var host: String
    /// Optional TCP port; `nil` uses the standard SMB port (445).
    public var port: Int?
    /// Target share name (e.g. `Music`). Leave empty to browse available shares on the host.
    public var shareName: String
    /// Account username; empty string authenticates as guest when allowed by the server.
    public var username: String
    /// Account password; normally resolved at runtime from `KeychainStore`.
    public var password: String
    /// Optional Windows / Active Directory domain or workgroup.
    public var domain: String
    /// When `true`, requires SMB3 transport encryption (`seal`).
    public var requireEncryption: Bool
    /// Network timeout in seconds for SMB operations.
    public var timeout: TimeInterval

    /// Creates an SMB configuration with explicit connection parameters.
    public init(
        host: String,
        port: Int? = nil,
        shareName: String = "",
        username: String = "",
        password: String = "",
        domain: String = "",
        requireEncryption: Bool = false,
        timeout: TimeInterval = 30
    ) {
        self.host = host
        self.port = port
        self.shareName = shareName.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))
        self.username = username
        self.password = password
        self.domain = domain
        self.requireEncryption = requireEncryption
        self.timeout = timeout
    }

    /// Creates an SMB configuration by parsing `account.serverURL` (e.g. `smb://nas.local:445/Music`).
    public init?(
        account: CloudAccount,
        password: String = "",
        domain: String = "",
        requireEncryption: Bool = false,
        timeout: TimeInterval = 30
    ) {
        guard let url = account.serverURL,
              url.scheme?.lowercased() == "smb",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        let share = url.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        self.init(
            host: host,
            port: url.port,
            shareName: share,
            username: account.username ?? url.user ?? "",
            password: password,
            domain: domain,
            requireEncryption: requireEncryption,
            timeout: timeout
        )
    }

    /// Base `smb://host[:port]` URL suitable for `AMSMB2.SMB2Manager`.
    public var serverURL: URL? {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "smb"
        components.host = trimmedHost
        if let port, port > 0, port <= 65_535 {
            components.port = port
        }
        return components.url
    }

    /// Full `smb://host[:port][/share]` URL representing this mount target.
    public var shareURL: URL? {
        guard let base = serverURL else { return nil }
        guard !shareName.isEmpty else { return base }
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = "/" + shareName
        return components?.url
    }
}

/// One advertised share on an SMB server.
public struct SMBShareInfo: Identifiable, Codable, Hashable, Sendable {
    public var id: String { name }
    /// Share name passed when connecting (e.g. `Music`).
    public var name: String
    /// Optional server-supplied remark/description.
    public var comment: String

    public init(name: String, comment: String = "") {
        self.name = name
        self.comment = comment
    }
}

/// One item returned by an SMB directory enumeration or stat call.
public struct SMBDirectoryEntry: Hashable, Sendable {
    public var name: String
    /// Path relative to the connected share root (without a leading slash).
    public var relativePath: String
    public var isDirectory: Bool
    public var fileSizeBytes: Int64?
    public var modifiedAt: Date?

    public init(
        name: String,
        relativePath: String,
        isDirectory: Bool,
        fileSizeBytes: Int64? = nil,
        modifiedAt: Date? = nil
    ) {
        self.name = name
        self.relativePath = relativePath
        self.isDirectory = isDirectory
        self.fileSizeBytes = fileSizeBytes
        self.modifiedAt = modifiedAt
    }
}

/// Pure path normalization and share-routing helpers for SMB mounts.
enum SMBPathNormalizer {
    /// Target share and share-relative path resolved from a provider path.
    struct ResolvedTarget: Hashable, Sendable {
        let shareName: String
        /// Path relative to the share root (empty string `""` denotes share root).
        let relativePath: String
        /// Normalized provider-facing path starting with `"/"`.
        let normalizedPath: String
    }

    /// Normalizes `rawPath` to a slash-separated path with a leading `/` and rejects `..` traversal.
    static func normalize(_ rawPath: String) throws -> String {
        let unified = rawPath.replacingOccurrences(of: "\\", with: "/")
        let rawSegments = unified.split(separator: "/", omittingEmptySubsequences: true)
        var cleanSegments: [String] = []
        for segment in rawSegments {
            if segment == "." { continue }
            if segment == ".." {
                throw CloudProviderError.unsupportedOperation(
                    description: "Path traversal is not permitted: \(rawPath)"
                )
            }
            cleanSegments.append(String(segment))
        }
        return cleanSegments.isEmpty ? "/" : "/" + cleanSegments.joined(separator: "/")
    }

    /// Resolves a provider path into a share name and in-share relative path.
    ///
    /// When `configuredShare` is non-empty, every path targets that share directly.
    /// When `configuredShare` is empty, the first path segment names the share.
    static func resolve(path rawPath: String, configuredShare: String) throws -> ResolvedTarget {
        let normalized = try normalize(rawPath)
        let segments = normalized.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let trimmedShare = configuredShare.trimmingCharacters(in: CharacterSet(charactersIn: "/\\"))

        if !trimmedShare.isEmpty {
            return ResolvedTarget(
                shareName: trimmedShare,
                relativePath: segments.joined(separator: "/"),
                normalizedPath: normalized
            )
        }

        guard let first = segments.first else {
            return ResolvedTarget(shareName: "", relativePath: "", normalizedPath: "/")
        }
        return ResolvedTarget(
            shareName: first,
            relativePath: segments.dropFirst().joined(separator: "/"),
            normalizedPath: normalized
        )
    }

    /// Formats a provider-facing absolute path from a share-relative path.
    static func providerPath(relativePath: String, shareName: String, configuredShare: String) -> String {
        let cleaned = relativePath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !configuredShare.isEmpty {
            return cleaned.isEmpty ? "/" : "/" + cleaned
        }
        if cleaned.isEmpty {
            return shareName.isEmpty ? "/" : "/" + shareName
        }
        return "/" + shareName + "/" + cleaned
    }

    /// Extracts a file extension for non-directory items (`nil` for directories or extensionless names).
    static func fileExtension(forName name: String, isDirectory: Bool) -> String? {
        guard !isDirectory else { return nil }
        let ext = URL(fileURLWithPath: name).pathExtension
        return ext.isEmpty ? nil : ext
    }
}
