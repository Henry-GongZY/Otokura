import Foundation
import PanMusicCore
@testable import PanMusicAudio

/// Provider serving bytes from an in-memory map, counting fetch calls so
/// cache-hit behavior can be asserted.
final class FileBackedProvider: CloudProviderProtocol, @unchecked Sendable {
    let account = CloudAccount(providerType: .localFiles, displayName: "Test Files")
    private let lock = NSLock()
    private var files: [String: Data]
    private(set) var fetchCount = 0
    var supportsByteRanges = true

    init(files: [String: Data]) {
        self.files = files
    }

    func setData(_ data: Data, for path: String) {
        lock.lock()
        defer { lock.unlock() }
        files[path] = data
    }

    func removeData(for path: String) {
        lock.lock()
        defer { lock.unlock() }
        files.removeValue(forKey: path)
    }

    func testConnection() async throws {}

    func listDirectory(at path: String) async throws -> [CloudItem] {
        []
    }

    func fileInfo(at path: String) async throws -> CloudFileInfo {
        let data = try storedDataOrThrow(for: path)
        return CloudFileInfo(
            path: path,
            sizeBytes: Int64(data.count),
            modificationDate: nil,
            supportsByteRanges: supportsByteRanges)
    }

    func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        incrementFetchCount()
        let data = try storedDataOrThrow(for: path)
        guard let range = byteRange else { return data }
        let size = Int64(data.count)
        guard range.lowerBound >= 0, range.upperBound <= size, range.lowerBound <= range.upperBound else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: size)
        }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    func downloadFile(at path: String, to destinationURL: URL) async throws {
        try storedDataOrThrow(for: path).write(to: destinationURL, options: .atomic)
    }

    func createDirectory(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "not supported")
    }

    func deleteItem(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "not supported")
    }

    func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "not supported")
    }

    // MARK: - Internals

    private func incrementFetchCount() {
        lock.lock()
        defer { lock.unlock() }
        fetchCount += 1
    }

    private func storedDataOrThrow(for path: String) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        guard let data = files[path] else { throw CloudProviderError.notFound(path: path) }
        return data
    }
}
