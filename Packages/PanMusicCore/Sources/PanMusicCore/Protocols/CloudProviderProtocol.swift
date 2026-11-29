import Foundation

/// Contract every mounted storage source must fulfill so that streaming,
/// downloading and browsing can treat WebDAV, SMB, local files and OAuth
/// drives uniformly.
public protocol CloudProviderProtocol: Sendable {
    /// The account this provider instance is bound to.
    var account: CloudAccount { get }

    /// Performs a lightweight liveness/auth check against the remote end.
    func testConnection() async throws

    /// Lists the immediate (non-recursive) children of the directory at `path`.
    func listDirectory(at path: String) async throws -> [CloudItem]

    /// Fetches size/timestamp/range-support metadata for the item at `path`.
    func fileInfo(at path: String) async throws -> CloudFileInfo

    /// Reads the bytes in `byteRange` (half-open, relative to file start);
    /// pass `nil` to fetch the whole content.
    func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data

    /// Downloads the full remote item to `destinationURL` (a local file URL).
    func downloadFile(at path: String, to destinationURL: URL) async throws

    /// Creates a directory at `path`.
    func createDirectory(at path: String) async throws

    /// Deletes the file or directory at `path`.
    func deleteItem(at path: String) async throws

    /// Moves/renames the item at `sourcePath` to `destinationPath`.
    func moveItem(from sourcePath: String, to destinationPath: String) async throws
}

public extension CloudProviderProtocol {
    /// Shared chunked download loop so concrete providers do not duplicate logic.
    ///
    /// Writes into a `.part` temporary file next to the destination and swaps
    /// it in only after the full content has been fetched.
    func downloadFile(at path: String, to destinationURL: URL) async throws {
        let info = try await fileInfo(at: path)
        let temporaryURL = destinationURL.deletingLastPathComponent()
            .appendingPathComponent(UUID().uuidString + ".part")
        guard FileManager.default.createFile(atPath: temporaryURL.path, contents: nil) else {
            throw CloudProviderError.unsupportedOperation(
                description: "Cannot create temporary file at \(temporaryURL.path)")
        }
        let handle = try FileHandle(forWritingTo: temporaryURL)
        defer { try? handle.close() }

        let chunkSize: Int64 = 512 * 1024
        var offset: Int64 = 0
        while offset < info.sizeBytes {
            let upperBound = min(offset + chunkSize, info.sizeBytes)
            let chunk = try await fetchBytes(at: path, byteRange: offset..<upperBound)
            try handle.write(contentsOf: chunk)
            offset = upperBound
        }
        try handle.close()

        do {
            _ = try FileManager.default.replaceItemAt(destinationURL, withItemAt: temporaryURL)
        } catch {
            // Destination may not exist yet (fresh download); move is sufficient.
            try FileManager.default.moveItem(at: temporaryURL, to: destinationURL)
        }
    }
}
