import Foundation
import PanMusicCore
@testable import PanMusicCloud

/// Provider over an in-memory map with optional per-chunk latency.
final class MockCloudProvider: CloudProviderProtocol, @unchecked Sendable {
    let account = CloudAccount(providerType: .webDAV, displayName: "Mock NAS")
    private struct State {
        var files: [String: Data] = [:]
        var directories: Set<String> = []
        var fetchCount = 0
    }

    private let lock = NSLock()
    private var state = State()
    var chunkDelayNanoseconds: UInt64 = 0
    var failingPaths: Set<String> = []

    init(files: [String: String] = [:]) {
        state.files = files.mapValues { Data($0.utf8) }
    }

    // MARK: - Sync lock helpers (never called while holding the lock elsewhere)

    private func read<T>(_ body: (State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(state)
    }

    private func mutate(_ body: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&state)
    }

    func seedDirectory(_ path: String) {
        mutate { $0.directories.insert(path) }
    }

    func removeFile(_ path: String) {
        mutate { $0.files.removeValue(forKey: path) }
    }

    func fetchCallCount() -> Int {
        read { $0.fetchCount }
    }

    // MARK: - CloudProviderProtocol

    func testConnection() async throws {}

    func listDirectory(at path: String) async throws -> [CloudItem] {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        let snapshot = read { state -> ([String: Data], Set<String>) in
            let implied = Self.impliedDirectories(of: state.files)
            let childDirs = state.directories
                .union(implied)
                .filter { $0.hasPrefix(prefix) && $0 != path && !$0.dropFirst(prefix.count).contains("/") }
            let childFiles = state.files.filter {
                $0.key.hasPrefix(prefix) && !$0.key.dropFirst(prefix.count).contains("/")
            }
            return (childFiles, childDirs)
        }

        let fileItems: [CloudItem] = snapshot.0
            .sorted { $0.key < $1.key }
            .map { entry in
                CloudItem(
                    id: entry.key,
                    accountID: account.id,
                    name: lastComponent(of: entry.key),
                    path: entry.key,
                    isDirectory: false,
                    fileSizeBytes: Int64(entry.value.count),
                    modifiedAt: nil,
                    fileExtension: entry.key.split(separator: ".").last.map(String.init))
            }
        let directoryItems: [CloudItem] = snapshot.1
            .sorted()
            .map { dirPath in
                CloudItem(
                    id: dirPath,
                    accountID: account.id,
                    name: lastComponent(of: dirPath),
                    path: dirPath,
                    isDirectory: true)
            }
        return directoryItems + fileItems
    }

    func fileInfo(at path: String) async throws -> CloudFileInfo {
        let data = try storedFileOrThrow(path)
        return CloudFileInfo(path: path, sizeBytes: Int64(data.count), modificationDate: nil, supportsByteRanges: true)
    }

    func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        mutate { $0.fetchCount += 1 }
        if failingPaths.contains(path) {
            throw CloudProviderError.network(description: "simulated failure for \(path)")
        }
        let data = try storedFileOrThrow(path)
        if chunkDelayNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: chunkDelayNanoseconds)
        }
        guard let range = byteRange else { return data }
        let size = Int64(data.count)
        guard range.lowerBound >= 0, range.upperBound <= size else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: size)
        }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    func downloadFile(at path: String, to destinationURL: URL) async throws {
        try storedFileOrThrow(path).write(to: destinationURL, options: .atomic)
    }

    func createDirectory(at path: String) async throws {
        seedDirectory(path)
    }

    func deleteItem(at path: String) async throws {
        removeFile(path)
    }

    func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        let data = try storedFileOrThrow(sourcePath)
        mutate {
            $0.files.removeValue(forKey: sourcePath)
            $0.files[destinationPath] = data
        }
    }

    // MARK: - Internals

    private static func impliedDirectories(of filePaths: [String: Data]) -> Set<String> {
        var implied: Set<String> = []
        for filePath in filePaths.keys {
            var components = filePath.split(separator: "/").map(String.init)
            components.removeLast()
            var accumulated = ""
            for component in components {
                accumulated += "/" + component
                implied.insert(accumulated)
            }
        }
        return implied
    }

    private func lastComponent(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? "/"
    }

    private func storedFileOrThrow(_ path: String) throws -> Data {
        let data = read { $0.files[path] }
        guard let data else { throw CloudProviderError.notFound(path: path) }
        return data
    }
}
