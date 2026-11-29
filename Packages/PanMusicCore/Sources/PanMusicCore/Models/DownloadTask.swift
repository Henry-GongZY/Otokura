import Foundation

/// Lifecycle state of an offline download task.
public enum DownloadState: String, Codable, CaseIterable, Hashable, Sendable {
    case pending
    case running
    case paused
    case completed
    case failed
    case cancelled
}

/// A persistent offline download job for one remote audio file.
public struct DownloadTask: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    /// Linked library track; may be back-filled after the download completes.
    public var trackID: UUID?
    public var cloudAccountID: UUID
    /// Normalized remote path within the owning account.
    public var remotePath: String
    public var fileName: String
    /// Local file path once the download completes.
    public var destinationFilePath: String?
    public var state: DownloadState
    public var downloadedBytes: Int64
    public var totalBytes: Int64?
    public var errorMessage: String?
    public var createdAt: Date
    public var updatedAt: Date

    /// Creates a task in `.pending` state.
    public init(
        id: UUID = UUID(),
        trackID: UUID? = nil,
        cloudAccountID: UUID,
        remotePath: String,
        fileName: String,
        destinationFilePath: String? = nil,
        state: DownloadState = .pending,
        downloadedBytes: Int64 = 0,
        totalBytes: Int64? = nil,
        errorMessage: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.trackID = trackID
        self.cloudAccountID = cloudAccountID
        self.remotePath = remotePath
        self.fileName = fileName
        self.destinationFilePath = destinationFilePath
        self.state = state
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Completion fraction in `[0, 1]`; `0` when the total size is unknown.
    public var progress: Double {
        guard let total = totalBytes, total > 0 else { return 0 }
        return min(max(Double(downloadedBytes) / Double(total), 0), 1)
    }
}
