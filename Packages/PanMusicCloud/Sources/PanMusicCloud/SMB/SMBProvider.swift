import Foundation
import PanMusicCore

/// `CloudProviderProtocol` implementation for SMB v2/v3 LAN NAS servers.
///
/// Supports both:
/// - **Share-scoped mounts** (`configuration.shareName` non-empty): all paths are
///   rooted directly at that share (e.g. `/Albums/song.flac`).
/// - **Host-scoped mounts** (`configuration.shareName` empty): `listDirectory(at: "/")`
///   enumerates advertised shares and paths route via `/<ShareName>/...`.
public actor SMBProvider: CloudProviderProtocol {
    public nonisolated let account: CloudAccount
    /// Immutable connection configuration for this SMB mount.
    public nonisolated let configuration: SMBConfiguration

    private let client: any SMBClientProtocol
    private var connectedShare: String?

    /// Creates a provider backed by a live `AMSMB2ClientAdapter`.
    public init(account: CloudAccount, configuration: SMBConfiguration) throws {
        self.account = account
        self.configuration = configuration
        self.client = try AMSMB2ClientAdapter(configuration: configuration)
    }

    /// Creates a provider by loading the password for `account` from `keychain`.
    public init(
        account: CloudAccount,
        keychain: KeychainStore,
        domain: String = "",
        requireEncryption: Bool = false,
        timeout: TimeInterval = 30
    ) throws {
        let password = try keychain.read(accountID: account.id, field: .password) ?? ""
        guard let config = SMBConfiguration(
            account: account,
            password: password,
            domain: domain,
            requireEncryption: requireEncryption,
            timeout: timeout
        ) else {
            throw CloudProviderError.unsupportedOperation(
                description: "CloudAccount \(account.displayName) does not have a valid smb:// URL"
            )
        }
        try self.init(account: account, configuration: config)
    }

    /// Creates a provider with an injected `SMBClientProtocol` (for testing or custom transports).
    public init(
        account: CloudAccount,
        configuration: SMBConfiguration,
        client: any SMBClientProtocol
    ) {
        self.account = account
        self.configuration = configuration
        self.client = client
    }

    // MARK: - SMB-specific operations

    /// Enumerates shares advertised by the SMB server.
    public func listShares(includeHidden: Bool = false) async throws -> [SMBShareInfo] {
        do {
            return try await client.listShares(includeHidden: includeHidden)
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } catch {
            throw SMBErrorMapper.map(error, path: "/")
        }
    }

    /// Disconnects the currently active share session.
    public func disconnect(gracefully: Bool = true) async throws {
        connectedShare = nil
        do {
            try await client.disconnectShare(gracefully: gracefully)
        } catch {
            throw SMBErrorMapper.map(error, path: "/")
        }
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        if configuration.shareName.isEmpty {
            _ = try await listShares(includeHidden: false)
            return
        }
        try await withConnectedShare(configuration.shareName, path: "/") {
            try await self.client.echo()
        }
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let target = try SMBPathNormalizer.resolve(path: path, configuredShare: configuration.shareName)
        if target.shareName.isEmpty {
            let shares = try await listShares(includeHidden: false)
            return shares.map { share in
                let sharePath = "/" + share.name
                return CloudItem(
                    id: sharePath,
                    accountID: account.id,
                    name: share.name,
                    path: sharePath,
                    isDirectory: true
                )
            }
        }

        let entries = try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.listDirectory(at: target.relativePath)
        }

        return entries.map { entry in
            let fullPath = SMBPathNormalizer.providerPath(
                relativePath: entry.relativePath,
                shareName: target.shareName,
                configuredShare: configuration.shareName
            )
            return CloudItem(
                id: fullPath,
                accountID: account.id,
                name: entry.name,
                path: fullPath,
                isDirectory: entry.isDirectory,
                fileSizeBytes: entry.isDirectory ? nil : entry.fileSizeBytes,
                modifiedAt: entry.modifiedAt,
                fileExtension: SMBPathNormalizer.fileExtension(forName: entry.name, isDirectory: entry.isDirectory)
            )
        }
        .sorted { $0.path < $1.path }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let target = try requireShareTarget(for: path)
        let entry = try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.itemAttributes(at: target.relativePath)
        }
        return CloudFileInfo(
            path: target.normalizedPath,
            sizeBytes: entry.fileSizeBytes ?? 0,
            modificationDate: entry.modifiedAt,
            supportsByteRanges: true
        )
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let target = try requireShareTarget(for: path)
        if let range = byteRange {
            guard range.lowerBound >= 0 else {
                throw CloudProviderError.rangeNotSatisfiable(path: target.normalizedPath, sizeBytes: 0)
            }
            let info = try await fileInfo(at: target.normalizedPath)
            guard range.lowerBound <= info.sizeBytes, range.upperBound <= info.sizeBytes else {
                throw CloudProviderError.rangeNotSatisfiable(
                    path: target.normalizedPath,
                    sizeBytes: info.sizeBytes
                )
            }
            if range.isEmpty {
                return Data()
            }
            return try await withConnectedShare(target.shareName, path: target.normalizedPath) {
                try await self.client.readBytes(at: target.relativePath, byteRange: range)
            }
        }

        return try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.readBytes(at: target.relativePath, byteRange: nil)
        }
    }

    public func downloadFile(at path: String, to destinationURL: URL) async throws {
        let target = try requireShareTarget(for: path)
        try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.downloadFile(at: target.relativePath, to: destinationURL)
        }
    }

    public func createDirectory(at path: String) async throws {
        let target = try requireShareTarget(for: path)
        guard !target.relativePath.isEmpty else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot create SMB share root")
        }
        try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.createDirectory(at: target.relativePath)
        }
    }

    public func deleteItem(at path: String) async throws {
        let target = try requireShareTarget(for: path)
        guard !target.relativePath.isEmpty else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot delete SMB share root")
        }
        try await withConnectedShare(target.shareName, path: target.normalizedPath) {
            try await self.client.removeItem(at: target.relativePath)
        }
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        let source = try requireShareTarget(for: sourcePath)
        let destination = try requireShareTarget(for: destinationPath)
        guard source.shareName == destination.shareName else {
            throw CloudProviderError.unsupportedOperation(
                description: "Cross-share SMB move is not supported (\(source.shareName) -> \(destination.shareName))"
            )
        }
        guard !source.relativePath.isEmpty, !destination.relativePath.isEmpty else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot move SMB share root")
        }
        try await withConnectedShare(source.shareName, path: source.normalizedPath) {
            try await self.client.moveItem(from: source.relativePath, to: destination.relativePath)
        }
    }

    // MARK: - Connection lifecycle

    private func requireShareTarget(for path: String) throws -> SMBPathNormalizer.ResolvedTarget {
        let target = try SMBPathNormalizer.resolve(path: path, configuredShare: configuration.shareName)
        guard !target.shareName.isEmpty else {
            throw CloudProviderError.unsupportedOperation(
                description: "Operation requires a share path: \(path)"
            )
        }
        return target
    }

    private func ensureConnected(to shareName: String) async throws {
        if connectedShare == shareName { return }
        if connectedShare != nil {
            try? await client.disconnectShare(gracefully: false)
            connectedShare = nil
        }
        try await client.connectShare(name: shareName, encrypted: configuration.requireEncryption)
        connectedShare = shareName
    }

    /// Runs `operation` on `shareName`, reconnecting once if the server dropped the session.
    private func withConnectedShare<T: Sendable>(
        _ shareName: String,
        path: String,
        operation: () async throws -> T
    ) async throws -> T {
        do {
            try await ensureConnected(to: shareName)
            return try await operation()
        } catch {
            if SMBErrorMapper.isConnectionDropped(error) {
                connectedShare = nil
                do {
                    try await ensureConnected(to: shareName)
                    return try await operation()
                } catch {
                    throw SMBErrorMapper.map(error, path: path)
                }
            }
            throw SMBErrorMapper.map(error, path: path)
        }
    }
}
