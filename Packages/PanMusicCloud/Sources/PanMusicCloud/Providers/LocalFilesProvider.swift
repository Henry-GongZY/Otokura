import Foundation
import PanMusicCore

/// One persisted directory bookmark (security-scoped or plain).
public struct DirectoryBookmark: Codable, Hashable, Sendable {
    /// User-facing name of the mounted folder.
    public var name: String
    /// Bookmark bytes as returned by `URL.bookmarkData()`.
    public var bookmarkData: Data
    /// Whether access requires `startAccessingSecurityScopedResource`.
    public var isSecurityScoped: Bool
    public var addedAt: Date

    public init(name: String, bookmarkData: Data, isSecurityScoped: Bool, addedAt: Date = Date()) {
        self.name = name
        self.bookmarkData = bookmarkData
        self.isSecurityScoped = isSecurityScoped
        self.addedAt = addedAt
    }
}

/// Persists directory bookmarks as a JSON document.
public actor DirectoryBookmarkStore {
    private let fileURL: URL

    /// Creates a store persisting to `fileURL` (created on demand).
    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Loads every persisted bookmark, oldest first.
    public func records() throws -> [DirectoryBookmark] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([DirectoryBookmark].self, from: data)
    }

    /// Adds (or replaces by name) a bookmark record.
    public func upsert(_ record: DirectoryBookmark) throws {
        var all = try records().filter { $0.name != record.name }
        all.append(record)
        let data = try JSONEncoder().encode(all)
        try data.write(to: fileURL, options: .atomic)
    }

    /// Removes the bookmark named `name`.
    @discardableResult
    public func remove(name: String) throws -> Bool {
        let all = try records()
        let remaining = all.filter { $0.name != name }
        guard remaining.count != all.count else { return false }
        let data = try JSONEncoder().encode(remaining)
        try data.write(to: fileURL, options: .atomic)
        return true
    }
}

/// Cloud provider over local files: the app's Documents directory plus
/// user-picked folders persisted as bookmarks.
///
/// Implements `CloudProviderProtocol` so browsing/streaming code can treat
/// local files exactly like remote mounts.
public struct LocalFilesProvider: CloudProviderProtocol {
    public let account: CloudAccount
    /// Root directory served by this provider (Documents by default).
    public let baseURL: URL
    /// Optional bookmark persistence; `nil` disables bookmark features.
    public let bookmarkStore: DirectoryBookmarkStore?

    /// Creates a provider rooted at `baseURL` (defaults to Documents).
    public init(
        account: CloudAccount = CloudAccount(providerType: .localFiles, displayName: "Local Files"),
        baseURL: URL? = nil,
        bookmarkStore: DirectoryBookmarkStore? = nil
    ) {
        self.account = account
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.baseURL = baseURL ?? documents
        self.bookmarkStore = bookmarkStore
    }

    // MARK: - Audio scanning

    /// Audio file extensions recognized during local scans.
    public static let audioExtensions: Set<String> = {
        Set(AudioFormat.allCases.map { $0.rawValue }.filter { $0 != AudioFormat.unknown.rawValue })
    }()

    /// Recursively collects audio file URLs under `rootURL`.
    public static func scanAudioFiles(rootURL: URL) throws -> [URL] {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]) else {
            return []
        }
        var results: [URL] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent as NSString
            guard audioExtensions.contains(name.pathExtension.lowercased()) else { continue }
            let isRegular = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
            if isRegular {
                results.append(url)
            }
        }
        return results.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Scans this provider's root for audio files.
    public func scanAudioFiles() throws -> [URL] {
        try Self.scanAudioFiles(rootURL: baseURL)
    }

    // MARK: - Bookmarks

    /// Persists a bookmark for `url` under `name` and resolves it back.
    @discardableResult
    public func addBookmark(name: String, for url: URL) async throws -> URL {
        guard let store = bookmarkStore else {
            throw CloudProviderError.unsupportedOperation(description: "Bookmark store not configured")
        }
        let isSecurityScoped = url.startAccessingSecurityScopedResource()
        defer {
            if isSecurityScoped {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        try await store.upsert(DirectoryBookmark(
            name: name,
            bookmarkData: data,
            isSecurityScoped: isSecurityScoped || url.path.contains("/Application Support/")))
        return try await resolveBookmark(name: name)
    }

    /// Resolves the persisted bookmark `name` to a live directory URL.
    public func resolveBookmark(name: String) async throws -> URL {
        guard let store = bookmarkStore else {
            throw CloudProviderError.unsupportedOperation(description: "Bookmark store not configured")
        }
        let records = try await store.records()
        guard let record = records.first(where: { $0.name == name }) else {
            throw CloudProviderError.notFound(path: name)
        }
        var stale = false
        let url = try URL(
            resolvingBookmarkData: record.bookmarkData,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &stale)
        if record.isSecurityScoped {
            url.startAccessingSecurityScopedResource()
        }
        return url
    }

    /// Removes the persisted bookmark `name`.
    public func removeBookmark(name: String) async throws {
        guard let store = bookmarkStore else {
            throw CloudProviderError.unsupportedOperation(description: "Bookmark store not configured")
        }
        _ = try await store.remove(name: name)
    }

    // MARK: - CloudProviderProtocol

    public func testConnection() async throws {
        var isDirectory: ObjCBool = false
        let fileManager = FileManager.default
        let exists = fileManager.fileExists(atPath: baseURL.path, isDirectory: &isDirectory)
        guard exists, isDirectory.boolValue else {
            throw CloudProviderError.notFound(path: baseURL.path)
        }
    }

    public func listDirectory(at path: String) async throws -> [CloudItem] {
        let directoryURL = try resolvedURL(for: path)
        let contents = try FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
        return contents
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { url in
                let keys: Set<URLResourceKey> = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
                let values = try? url.resourceValues(forKeys: keys)
                let isDirectory = values?.isDirectory ?? false
                return CloudItem(
                    id: relativePath(for: url),
                    accountID: account.id,
                    name: url.lastPathComponent,
                    path: relativePath(for: url),
                    isDirectory: isDirectory,
                    fileSizeBytes: isDirectory ? nil : values.map { Int64($0.fileSize ?? 0) },
                    modifiedAt: values?.contentModificationDate,
                    fileExtension: isDirectory ? nil : url.pathExtension)
            }
    }

    public func fileInfo(at path: String) async throws -> CloudFileInfo {
        let fileURL = try resolvedURL(for: path)
        let values = try fileURL.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return CloudFileInfo(
            path: path,
            sizeBytes: Int64(values.fileSize ?? 0),
            modificationDate: values.contentModificationDate,
            supportsByteRanges: true)
    }

    public func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        let fileURL = try resolvedURL(for: path)
        let data = try Data(contentsOf: fileURL)
        guard let range = byteRange else { return data }
        let size = Int64(data.count)
        guard range.lowerBound >= 0, range.upperBound <= size, range.lowerBound <= range.upperBound else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: size)
        }
        return data.subdata(in: Int(range.lowerBound)..<Int(range.upperBound))
    }

    /// Copies the file directly instead of the chunked default download.
    public func downloadFile(at path: String, to destinationURL: URL) async throws {
        let fileURL = try resolvedURL(for: path)
        let directory = destinationURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: destinationURL)
        try FileManager.default.copyItem(at: fileURL, to: destinationURL)
    }

    public func createDirectory(at path: String) async throws {
        let url = try resolvedURL(for: path, allowMissing: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func deleteItem(at path: String) async throws {
        try FileManager.default.removeItem(at: try resolvedURL(for: path))
    }

    public func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        try FileManager.default.moveItem(
            at: try resolvedURL(for: sourcePath),
            to: try resolvedURL(for: destinationPath, allowMissing: true))
    }

    // MARK: - Path resolution

    /// Resolves `path` inside `baseURL`, rejecting traversal outside the root.
    /// When `allowMissing` is set the existence check is skipped (used by
    /// create/move destinations).
    private func resolvedURL(for path: String, allowMissing: Bool = false) throws -> URL {
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        let relative = trimmed.isEmpty ? "." : trimmed
        let candidate = baseURL.appendingPathComponent(relative).standardizedFileURL
        let root = baseURL.standardizedFileURL
        guard candidate.path == root.path || candidate.path.hasPrefix(root.path + "/") else {
            throw CloudProviderError.unsupportedOperation(description: "Path escapes root: \(path)")
        }
        if !allowMissing {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory) else {
                throw CloudProviderError.notFound(path: path)
            }
        }
        return candidate
    }

    private func relativePath(for url: URL) -> String {
        let standardized = url.standardizedFileURL
        let root = baseURL.standardizedFileURL
        guard standardized.path.hasPrefix(root.path) else { return url.lastPathComponent }
        let suffix = String(standardized.path.dropFirst(root.path.count))
        return suffix.hasPrefix("/") ? suffix : "/" + suffix
    }
}
