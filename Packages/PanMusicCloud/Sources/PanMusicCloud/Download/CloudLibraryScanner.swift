import Foundation
import PanMusicCore

/// Summary of one incremental scan pass.
public struct ScanSummary: Hashable, Sendable {
    /// Remote entries visited (files + directories).
    public var scanned: Int
    /// New tracks inserted into the library.
    public var added: Int
    /// Tracks skipped because they were already present.
    public var skipped: Int

    public init(scanned: Int = 0, added: Int = 0, skipped: Int = 0) {
        self.scanned = scanned
        self.added = added
        self.skipped = skipped
    }
}

/// Recursively scans a mounted cloud provider and ingests audio files into
/// the library (deduplicated by `(accountID, cloudPath)`).
public actor CloudLibraryScanner {
    private let repository: any LibraryRepositoryProtocol
    /// Guard against pathological server structures.
    private let maxDepth: Int

    /// Creates a scanner writing into `repository`.
    public init(repository: any LibraryRepositoryProtocol, maxDepth: Int = 16) {
        self.repository = repository
        self.maxDepth = maxDepth
    }

    /// Scan pass parameters shared across the recursion.
    private struct ScanContext {
        let provider: any CloudProviderProtocol
        let accountID: UUID
        let existingPaths: Set<String>
    }

    /// Scans `provider` from `rootPath` and upserts new audio tracks.
    public func scan(
        provider: any CloudProviderProtocol,
        accountID: UUID,
        rootPath: String = "/"
    ) async throws -> ScanSummary {
        let existing = try await existingCloudPaths(accountID: accountID)
        let context = ScanContext(provider: provider, accountID: accountID, existingPaths: existing)
        var summary = ScanSummary()
        try await scanDirectory(context: context, path: rootPath, depth: 0, summary: &summary)
        return summary
    }

    // MARK: - Internals

    private func existingCloudPaths(accountID: UUID) async throws -> Set<String> {
        let tracks = try await repository.allTracks()
        return Set(tracks.filter { $0.cloudAccountID == accountID }.compactMap { $0.cloudPath })
    }

    private func scanDirectory(
        context: ScanContext,
        path: String,
        depth: Int,
        summary: inout ScanSummary
    ) async throws {
        guard depth <= maxDepth else { return }
        let items = try await context.provider.listDirectory(at: path)
        for item in items {
            summary.scanned += 1
            if item.isDirectory {
                try await scanDirectory(
                    context: context,
                    path: item.path,
                    depth: depth + 1,
                    summary: &summary)
                continue
            }
            guard isAudioFile(item) else { continue }
            if context.existingPaths.contains(item.path) {
                summary.skipped += 1
                continue
            }
            let track = makeTrack(from: item, accountID: context.accountID)
            try await repository.upsert(track: track)
            summary.added += 1
        }
    }

    private func isAudioFile(_ item: CloudItem) -> Bool {
        guard let fileExtension = item.fileExtension?.lowercased() else { return false }
        return AudioFormat(fileExtension: fileExtension) != .unknown
    }

    private func makeTrack(from item: CloudItem, accountID: UUID) -> Track {
        let title = item.name
            .split(separator: ".")
            .dropLast()
            .joined(separator: ".")
        let format = AudioFormat(fileExtension: item.fileExtension ?? "")
        return Track(
            title: title.isEmpty ? item.name : title,
            quality: AudioQualityInfo(format: format),
            fileName: item.name,
            fileSizeBytes: item.fileSizeBytes,
            cloudAccountID: accountID,
            cloudPath: item.path,
            addedAt: Date())
    }
}
