import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
/// Platform image type used for in-memory artwork caching.
public typealias ArtworkImage = UIImage
#else
import AppKit
public typealias ArtworkImage = NSImage
#endif

/// In-memory + on-disk artwork cache keyed by SHA256 content hash.
///
/// Every artwork item keeps its original bytes and a downscaled JPEG
/// thumbnail on disk; decoded images are memoized in an `NSCache`. When a
/// `diskSizeLimit` is configured, least-recently-used entries are evicted
/// (based on thumbnail access dates) until the total size fits again.
public actor ArtworkCache {
    private let memoryCache = NSCache<NSString, ArtworkImage>()
    private let baseURL: URL
    private let thumbnailPixelSize: Int
    private let diskSizeLimit: Int64?

    nonisolated private var thumbnailsDirectory: URL {
        baseURL.appendingPathComponent("thumbnails", isDirectory: true)
    }

    nonisolated private var originalsDirectory: URL {
        baseURL.appendingPathComponent("originals", isDirectory: true)
    }

    /// Creates the cache and ensures its storage directories exist.
    public init(
        directory: URL,
        thumbnailPixelSize: Int = 300,
        diskSizeLimit: Int64? = nil,
        memoryByteLimit: Int = 32 * 1024 * 1024
    ) {
        baseURL = directory
        self.thumbnailPixelSize = thumbnailPixelSize
        self.diskSizeLimit = diskSizeLimit
        memoryCache.totalCostLimit = memoryByteLimit
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
    }

    /// SHA256 hex digest used as the artwork cache key.
    public static func contentHash(for data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Store / Read

    /// Stores artwork bytes under `hash` (computed when omitted) and refreshes
    /// the in-memory thumbnail. Returns the hash used.
    @discardableResult
    public func storeArtwork(_ data: Data, hash: String? = nil) async throws -> String {
        let artworkHash = hash ?? Self.contentHash(for: data)
        let originalURL = originalsDirectory.appendingPathComponent("\(artworkHash).data")
        try data.write(to: originalURL, options: .atomic)

        if let thumbnail = Self.thumbnailData(from: data, maxPixelSize: thumbnailPixelSize) {
            let thumbnailURL = thumbnailsDirectory.appendingPathComponent("\(artworkHash).jpg")
            try thumbnail.write(to: thumbnailURL, options: .atomic)
            if let image = ArtworkImage(data: thumbnail) {
                memoryCache.setObject(image, forKey: artworkHash as NSString, cost: thumbnail.count)
            }
        }

        if let limit = diskSizeLimit {
            enforceDiskLimit(limit)
        }
        return artworkHash
    }

    /// Decoded thumbnail for `hash`; `nil` when nothing is cached.
    public func image(forHash hash: String) -> ArtworkImage? {
        if let cached = memoryCache.object(forKey: hash as NSString) {
            return cached
        }
        let thumbnailURL = thumbnailsDirectory.appendingPathComponent("\(hash).jpg")
        guard let data = try? Data(contentsOf: thumbnailURL) else { return nil }
        touch(thumbnailURL)
        guard let image = ArtworkImage(data: data) else { return nil }
        memoryCache.setObject(image, forKey: hash as NSString, cost: data.count)
        return image
    }

    /// Original, full-size artwork bytes for `hash`.
    public func originalData(forHash hash: String) -> Data? {
        let originalURL = originalsDirectory.appendingPathComponent("\(hash).data")
        return try? Data(contentsOf: originalURL)
    }

    // MARK: - Management

    /// Removes one artwork entry (memory + thumbnail + original).
    public func removeArtwork(hash: String) {
        memoryCache.removeObject(forKey: hash as NSString)
        let thumbnailURL = thumbnailsDirectory.appendingPathComponent("\(hash).jpg")
        let originalURL = originalsDirectory.appendingPathComponent("\(hash).data")
        try? FileManager.default.removeItem(at: thumbnailURL)
        try? FileManager.default.removeItem(at: originalURL)
    }

    /// Drops every cached artwork (memory + disk).
    public func clearAll() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: thumbnailsDirectory)
        try? FileManager.default.removeItem(at: originalsDirectory)
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: originalsDirectory, withIntermediateDirectories: true)
    }

    /// Total bytes occupied by thumbnails and originals on disk.
    public func totalDiskSize() -> Int64 {
        directorySize(thumbnailsDirectory) + directorySize(originalsDirectory)
    }

    /// Deletes least-recently-used entries until the disk usage fits `limit`.
    public func enforceDiskLimit(_ limit: Int64) {
        var total = totalDiskSize()
        guard total > limit else { return }

        let entries = thumbnailsDirectoryEntryDates()
            .sorted { $0.date < $1.date }
        for entry in entries where total > limit {
            let hash = entry.hash
            let thumbnailURL = thumbnailsDirectory.appendingPathComponent("\(hash).jpg")
            let originalURL = originalsDirectory.appendingPathComponent("\(hash).data")
            let thumbnailSize = fileSize(at: thumbnailURL)
            let originalSize = fileSize(at: originalURL)
            removeArtwork(hash: hash)
            total -= thumbnailSize + originalSize
        }
    }

    // MARK: - Diagnostics

    /// Thumbnail bytes for `hash`, bypassing the memory cache.
    func thumbnailDataForTest(hash: String) -> Data? {
        let thumbnailURL = thumbnailsDirectory.appendingPathComponent("\(hash).jpg")
        return try? Data(contentsOf: thumbnailURL)
    }

    /// Disk bytes occupied by one entry (thumbnail + original).
    func diskSize(forHash hash: String) -> Int64 {
        fileSize(at: thumbnailsDirectory.appendingPathComponent("\(hash).jpg"))
            + fileSize(at: originalsDirectory.appendingPathComponent("\(hash).data"))
    }

    /// Overrides the LRU timestamp of an entry (diagnostics/tests).
    func setTestModificationDates(hash: String, date: Date) {
        for url in [thumbnailsDirectory.appendingPathComponent("\(hash).jpg"),
                    originalsDirectory.appendingPathComponent("\(hash).data")] {
            try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
    }

    // MARK: - Helpers

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return 0
        }
        return (attributes[.size] as? Int64) ?? 0
    }

    private func directorySize(_ directory: URL) -> Int64 {
        let fileManager = FileManager.default
        let pattern: [URLResourceKey] = [.fileSizeKey]
        let contents = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: pattern)
        guard let contents else {
            return 0
        }
        return contents.reduce(0) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    private func thumbnailsDirectoryEntryDates() -> [(hash: String, date: Date)] {
        let fileManager = FileManager.default
        guard let contents = try? fileManager.contentsOfDirectory(
            at: thumbnailsDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey]) else {
            return []
        }
        return contents.compactMap { url in
            let hash = url.deletingPathExtension().lastPathComponent
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let date = values?.contentModificationDate ?? .distantPast
            return (hash, date)
        }
    }

    /// Downscales image bytes to a JPEG thumbnail with `maxPixelSize` bound.
    private static func thumbnailData(from data: Data, maxPixelSize: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
