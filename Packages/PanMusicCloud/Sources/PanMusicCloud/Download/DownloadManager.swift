import Foundation
import PanMusicCore

/// Actor-managed offline download queue.
///
/// - Runs at most `maxConcurrentDownloads` jobs at a time.
/// - Writes into `<destination>/<uuid>.part` temp files and swaps them in on
///   completion.
/// - Supports pause/resume (keeps partial bytes), retry and cancel.
/// - Broadcasts every state change on `progressStream()` and persists task
///   rows through the repository when one is provided.
public actor DownloadManager {
    public static let maxConcurrentDownloads = 3
    /// Chunk size used for ranged fetches (512 KB).
    public static let chunkSizeBytes = 512 * 1024

    private let repository: (any LibraryRepositoryProtocol)?
    private let destinationDirectory: URL

    private var tasks: [UUID: DownloadTask] = [:]
    private var providers: [UUID: any CloudProviderProtocol] = [:]
    private var runningIDs: Set<UUID> = []
    private var pausedIDs: Set<UUID> = []
    private var cancelledIDs: Set<UUID> = []
    private var progressContinuations: [AsyncStream<DownloadTask>.Continuation] = []

    /// Creates the manager; downloads land in `destinationDirectory`.
    public init(repository: (any LibraryRepositoryProtocol)? = nil, destinationDirectory: URL) {
        self.repository = repository
        self.destinationDirectory = destinationDirectory
        try? FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
    }

    deinit {
        for continuation in progressContinuations {
            continuation.finish()
        }
    }

    // MARK: - Public API

    /// Enqueues a download for one remote file.
    @discardableResult
    public func enqueue(
        trackID: UUID?,
        cloudAccountID: UUID,
        provider: any CloudProviderProtocol,
        remotePath: String,
        fileName: String
    ) async throws -> DownloadTask {
        var task = DownloadTask(
            trackID: trackID,
            cloudAccountID: cloudAccountID,
            remotePath: remotePath,
            fileName: Self.sanitized(fileName),
            totalBytes: try? await provider.fileInfo(at: remotePath).sizeBytes)
        if let info = try? await provider.fileInfo(at: remotePath) {
            task.totalBytes = info.sizeBytes
        }
        tasks[task.id] = task
        providers[task.id] = provider
        await persist(task)
        broadcast(task)
        pump()
        return task
    }

    /// Pauses a pending or running task (partial bytes are kept).
    public func pause(id: UUID) {
        pausedIDs.insert(id)
        guard var task = tasks[id], task.state == .pending || task.state == .running else { return }
        task.state = .paused
        task.updatedAt = Date()
        tasks[id] = task
        Task {
            await persistAndBroadcast(task)
        }
    }

    /// Resumes a paused task.
    public func resume(id: UUID) {
        pausedIDs.remove(id)
        guard var task = tasks[id], task.state == .paused else { return }
        task.state = .pending
        task.updatedAt = Date()
        tasks[id] = task
        Task {
            await persistAndBroadcast(task)
            await self.pump()
        }
    }

    /// Cancels a task; running jobs stop at the next chunk boundary.
    public func cancel(id: UUID) {
        cancelledIDs.insert(id)
        pausedIDs.remove(id)
        guard var task = tasks[id], task.state != .completed else { return }
        task.state = .cancelled
        task.updatedAt = Date()
        tasks[id] = task
        removeTemporaryFile(for: task)
        Task {
            await persistAndBroadcast(task)
            await self.finishRun(id: id)
        }
    }

    /// Retries a failed or cancelled task from the beginning.
    @discardableResult
    public func retry(id: UUID) async -> DownloadTask? {
        guard var task = tasks[id], task.state == .failed || task.state == .cancelled else { return nil }
        task.state = .pending
        task.downloadedBytes = 0
        task.errorMessage = nil
        task.updatedAt = Date()
        tasks[id] = task
        cancelledIDs.remove(id)
        removeTemporaryFile(for: task)
        await persistAndBroadcast(task)
        pump()
        return task
    }

    /// Snapshot of one task.
    public func task(id: UUID) -> DownloadTask? {
        tasks[id]
    }

    /// Removes a task from tracking and deletes its persisted row.
    public func deleteTask(id: UUID) async {
        tasks.removeValue(forKey: id)
        providers.removeValue(forKey: id)
        runningIDs.remove(id)
        pausedIDs.remove(id)
        if let repository {
            try? await repository.deleteDownloadTask(id: id)
        }
    }

    /// All tasks, newest first.
    public func allTasks() -> [DownloadTask] {
        tasks.values.sorted { $0.createdAt > $1.createdAt }
    }

    /// Total bytes occupied by completed offline files in `destinationDirectory`.
    public func totalStorageBytes() -> Int64 {
        let fileManager = FileManager.default
        guard let urls = try? fileManager.contentsOfDirectory(
            at: destinationDirectory,
            includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return urls.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    /// Number of tasks currently transferring.
    public func runningCount() -> Int {
        runningIDs.count
    }

    /// Live stream of task state changes.
    public func progressStream() -> AsyncStream<DownloadTask> {
        let (stream, continuation) = AsyncStream.makeStream(of: DownloadTask.self)
        progressContinuations.append(continuation)
        return stream
    }

    // MARK: - Scheduling

    private func pump() {
        while runningIDs.count < Self.maxConcurrentDownloads {
            guard let next = tasks.values
                .filter({ $0.state == .pending && !runningIDs.contains($0.id) })
                .sorted(by: { $0.createdAt < $1.createdAt })
                .first else {
                return
            }
            runningIDs.insert(next.id)
            Task {
                await self.runTask(id: next.id)
            }
        }
    }

    private func finishRun(id: UUID) {
        runningIDs.remove(id)
        pump()
    }

    // MARK: - Execution

    private func runTask(id: UUID) async {
        guard var state = tasks[id], let provider = providers[id] else {
            await finishRun(id: id)
            return
        }
        // A task cancelled before its job started must never flip to running.
        guard state.state == .pending else {
            await finishRun(id: id)
            return
        }
        state.state = .running
        state.updatedAt = Date()
        tasks[id] = state
        await persistAndBroadcast(state)

        do {
            let total = try await resolveTotalSize(state: state, provider: provider)
            state.totalBytes = total
            tasks[id] = state

            let temporaryURL = destinationDirectory.appendingPathComponent("\(id.uuidString).part")
            try prepareTemporaryFile(at: temporaryURL, downloadedBytes: state.downloadedBytes)
            let handle = try FileHandle(forWritingTo: temporaryURL)
            // Appending mode: `forWritingTo` opens at position 0, which would
            // overwrite the already-downloaded prefix on resume.
            try handle.seekToEndOfFile()
            defer { try? handle.close() }

            let finishedEarly = try await transferChunks(
                id: id, state: state, provider: provider, handle: handle, total: total)
            if finishedEarly {
                await finishRun(id: id)
                return
            }

            try? handle.close()
            let destinationURL = destinationDirectory.appendingPathComponent(state.fileName)
            try? FileManager.default.removeItem(at: destinationURL)
            try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)

            state.state = .completed
            state.downloadedBytes = total
            state.destinationFilePath = destinationURL.path
            state.updatedAt = Date()
            tasks[id] = state
            await persistAndBroadcast(state)
            await linkTrackFilePath(trackID: state.trackID, filePath: destinationURL.path)
            await finishRun(id: id)
        } catch {
            var failed = tasks[id] ?? state
            failed.state = cancelledIDs.contains(id) ? .cancelled : .failed
            failed.errorMessage = "\(error)"
            failed.updatedAt = Date()
            tasks[id] = failed
            removeTemporaryFile(for: failed)
            await persistAndBroadcast(failed)
            await finishRun(id: id)
        }
    }

    /// Resolves the total byte size, falling back to a HEAD/PROPFIND query.
    private func resolveTotalSize(
        state: DownloadTask,
        provider: any CloudProviderProtocol
    ) async throws -> Int64 {
        if let total = state.totalBytes {
            return total
        }
        let info = try? await provider.fileInfo(at: state.remotePath)
        return info?.sizeBytes ?? 0
    }

    /// Streams chunks from `offset` to `total`; returns `true` when the loop
    /// ended early because the task was paused or cancelled.
    private func transferChunks(
        id: UUID,
        state: DownloadTask,
        provider: any CloudProviderProtocol,
        handle: FileHandle,
        total: Int64
    ) async throws -> Bool {
        var offset = state.downloadedBytes
        while offset < total {
            if cancelledIDs.contains(id) || pausedIDs.contains(id) {
                // Re-read so the cancel/pause transition is preserved.
                var current = tasks[id] ?? state
                current.downloadedBytes = offset
                current.updatedAt = Date()
                tasks[id] = current
                await persistAndBroadcast(current)
                return true
            }
            let upperBound = min(offset + Int64(Self.chunkSizeBytes), total)
            let chunk = try await provider.fetchBytes(at: state.remotePath, byteRange: offset..<upperBound)
            try handle.write(contentsOf: chunk)
            offset = upperBound
            // Re-read before writing back so concurrent pause/cancel
            // transitions are never clobbered by the local copy.
            var progress = tasks[id] ?? state
            progress.downloadedBytes = offset
            progress.updatedAt = Date()
            tasks[id] = progress
            await persistAndBroadcast(progress)
        }
        return false
    }

    /// Ensures the `.part` file matches the resume offset.
    private func prepareTemporaryFile(at url: URL, downloadedBytes: Int64) throws {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        if downloadedBytes > 0,
           fileManager.fileExists(atPath: url.path),
           let attributes = try? fileManager.attributesOfItem(atPath: url.path),
           (attributes[.size] as? Int64) == downloadedBytes {
            return
        }
        try? fileManager.removeItem(at: url)
        guard fileManager.createFile(atPath: url.path, contents: nil) else {
            throw CloudProviderError.unsupportedOperation(description: "Cannot create temp file")
        }
    }

    private func removeTemporaryFile(for task: DownloadTask) {
        let temporaryURL = destinationDirectory.appendingPathComponent("\(task.id.uuidString).part")
        try? FileManager.default.removeItem(at: temporaryURL)
    }

    private func linkTrackFilePath(trackID: UUID?, filePath: String) async {
        guard let trackID, let repository else { return }
        guard var track = try? await repository.track(id: trackID) else { return }
        track.filePath = filePath
        try? await repository.upsert(track: track)
    }

    // MARK: - Plumbing

    private func persist(_ task: DownloadTask) async {
        guard let repository else { return }
        try? await repository.upsert(downloadTask: task)
    }

    private func persistAndBroadcast(_ task: DownloadTask) async {
        await persist(task)
        broadcast(task)
    }

    private func broadcast(_ task: DownloadTask) {
        for continuation in progressContinuations {
            continuation.yield(task)
        }
    }

    /// Strips path separators from user-controlled file names.
    static func sanitized(_ fileName: String) -> String {
        fileName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\\", with: "_")
    }
}
