import AMSMB2
import Foundation
import PanMusicCore

/// Production `SMBClientProtocol` backed by `AMSMB2.SMB2Manager` (SMB v2/v3 over libsmb2).
public final class AMSMB2ClientAdapter: SMBClientProtocol, @unchecked Sendable {
    private let manager: SMB2Manager

    /// Creates an adapter for `configuration`, validating the SMB server URL.
    public init(configuration: SMBConfiguration) throws {
        guard let serverURL = configuration.serverURL else {
            throw CloudProviderError.unsupportedOperation(
                description: "Invalid SMB server host: \(configuration.host)"
            )
        }
        let credential: URLCredential?
        if configuration.username.isEmpty && configuration.password.isEmpty {
            credential = nil
        } else {
            credential = URLCredential(
                user: configuration.username,
                password: configuration.password,
                persistence: .forSession
            )
        }
        guard let manager = SMB2Manager(
            url: serverURL,
            domain: configuration.domain,
            credential: credential
        ) else {
            throw CloudProviderError.unsupportedOperation(
                description: "Cannot initialize SMB2Manager for \(serverURL.absoluteString)"
            )
        }
        manager.timeout = configuration.timeout
        self.manager = manager
    }

    public func connectShare(name: String, encrypted: Bool) async throws {
        try await manager.connectShare(name: name, encrypted: encrypted)
    }

    public func disconnectShare(gracefully: Bool) async throws {
        try await manager.disconnectShare(gracefully: gracefully)
    }

    public func echo() async throws {
        try await manager.echo()
    }

    public func listShares(includeHidden: Bool) async throws -> [SMBShareInfo] {
        let shares = try await manager.listShares(enumerateHidden: includeHidden)
        return shares.map { SMBShareInfo(name: $0.name, comment: $0.comment) }
    }

    public func listDirectory(at relativePath: String) async throws -> [SMBDirectoryEntry] {
        let rawEntries: [[URLResourceKey: any Sendable]] = try await withCheckedThrowingContinuation { continuation in
            manager.contentsOfDirectory(atPath: relativePath, recursive: false) { result in
                continuation.resume(with: result)
            }
        }
        return rawEntries.compactMap { Self.entry(from: $0, parentRelativePath: relativePath) }
    }

    public func itemAttributes(at relativePath: String) async throws -> SMBDirectoryEntry {
        let attributes = try await manager.attributesOfItem(atPath: relativePath)
        guard let parsed = Self.entry(from: attributes, fallbackPath: relativePath) else {
            throw CloudProviderError.notFound(path: "/" + relativePath)
        }
        return parsed
    }

    public func readBytes(at relativePath: String, byteRange: Range<Int64>?) async throws -> Data {
        if let range = byteRange {
            guard !range.isEmpty else { return Data() }
            return try await manager.contents(atPath: relativePath, range: range)
        }
        return try await manager.contents(atPath: relativePath, range: Range<Int64>?.none)
    }

    public func downloadFile(at relativePath: String, to destinationURL: URL) async throws {
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let temporaryURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString + ".part")
        do {
            try await manager.downloadItem(atPath: relativePath, to: temporaryURL, progress: nil)
            try Self.replaceDestination(destinationURL, with: temporaryURL)
        } catch {
            try? FileManager.default.removeItem(at: temporaryURL)
            throw error
        }
    }

    public func createDirectory(at relativePath: String) async throws {
        try await manager.createDirectory(atPath: relativePath)
    }

    public func removeItem(at relativePath: String) async throws {
        try await manager.removeItem(atPath: relativePath)
    }

    public func moveItem(from sourceRelativePath: String, to destinationRelativePath: String) async throws {
        try await manager.moveItem(atPath: sourceRelativePath, toPath: destinationRelativePath)
    }

    // MARK: - Attribute conversion helpers

    static func entry(
        from attributes: [URLResourceKey: any Sendable],
        parentRelativePath: String
    ) -> SMBDirectoryEntry? {
        guard let name = attributes.name, !name.isEmpty else { return nil }
        let isDir = attributes.isDirectory
        let trimmedParent = parentRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let relative = trimmedParent.isEmpty ? name : "\(trimmedParent)/\(name)"
        return SMBDirectoryEntry(
            name: name,
            relativePath: relative,
            isDirectory: isDir,
            fileSizeBytes: isDir ? nil : attributes.fileSize,
            modifiedAt: attributes.contentModificationDate
        )
    }

    static func entry(
        from attributes: [URLResourceKey: any Sendable],
        fallbackPath: String
    ) -> SMBDirectoryEntry? {
        let cleaned = fallbackPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let name = attributes.name
            ?? cleaned.split(separator: "/").last.map(String.init)
            ?? ""
        let isDir = attributes.isDirectory
        return SMBDirectoryEntry(
            name: name,
            relativePath: cleaned,
            isDirectory: isDir,
            fileSizeBytes: isDir ? nil : attributes.fileSize,
            modifiedAt: attributes.contentModificationDate
        )
    }

    private static func replaceDestination(_ destinationURL: URL, with temporaryURL: URL) throws {
        do {
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: temporaryURL)
        } catch {
            try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
        }
    }
}
