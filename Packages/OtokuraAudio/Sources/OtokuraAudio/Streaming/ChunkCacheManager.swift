import CryptoKit
import Foundation

/// Disk-backed chunk cache for streamed remote files.
///
/// Files are split into `chunkSizeBytes` blocks; each block is stored under
/// `<directory>/<fileHash>/<index>.bin` so re-requested ranges hit the disk
/// instead of the network ("边播边存").
public actor ChunkCacheManager {
    /// Fixed chunk size (512 KB) shared with the streaming proxy.
    public static let chunkSizeBytes = 512 * 1024

    private let directory: URL

    /// Creates the manager and ensures its directory exists.
    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Stable cache key derived from the remote path.
    public static func fileHash(for path: String) -> String {
        SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Chunk directory for `fileHash`.
    private func fileDirectory(_ fileHash: String) -> URL {
        directory.appendingPathComponent(fileHash, isDirectory: true)
    }

    private func chunkURL(fileHash: String, index: Int) -> URL {
        fileDirectory(fileHash).appendingPathComponent("\(index).bin")
    }

    // MARK: - Operations

    /// Returns the cached chunk, or `nil` on a miss.
    public func cachedChunk(fileHash: String, index: Int) -> Data? {
        let url = chunkURL(fileHash: fileHash, index: index)
        return try? Data(contentsOf: url)
    }

    /// Persists a chunk (atomic write).
    public func storeChunk(_ data: Data, fileHash: String, index: Int) throws {
        let fileDirectoryURL = fileDirectory(fileHash)
        try FileManager.default.createDirectory(at: fileDirectoryURL, withIntermediateDirectories: true)
        try data.write(to: chunkURL(fileHash: fileHash, index: index), options: .atomic)
    }

    /// Removes every cached chunk of one file.
    public func clearFile(fileHash: String) {
        try? FileManager.default.removeItem(at: fileDirectory(fileHash))
    }

    /// Drops the entire chunk cache.
    public func clearAll() {
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    /// Total bytes occupied by cached chunks.
    public func totalSize() -> Int64 {
        let fileManager = FileManager.default
        let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        guard let fileHashes = contents else {
            return 0
        }
        return fileHashes.reduce(0) { sum, fileDirectoryURL in
            guard let chunks = try? fileManager.contentsOfDirectory(
                at: fileDirectoryURL,
                includingPropertiesForKeys: [.fileSizeKey]) else {
                return sum
            }
            return sum + chunks.reduce(0) { chunkSum, chunkURL in
                let size = (try? chunkURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return chunkSum + Int64(size)
            }
        }
    }
}
