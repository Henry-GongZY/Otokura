import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PanMusicLibrary

final class ArtworkCacheTests: XCTestCase {
    /// Renders a solid-color JPEG of the requested size; `hue` varies the
    /// pixel content so two calls never produce byte-identical images.
    private func makeJPEG(width: Int, height: Int, hue: Int = 0) -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let level = Double(hue % 255) / 255.0
        context?.setFillColor(CGColor(red: 0.9 - level, green: 0.2 + level, blue: 0.3 + level, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))

        let output = NSMutableData()
        if let image = context?.makeImage(),
           let destination = CGImageDestinationCreateWithData(
               output, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return output as Data
    }

    private func makeCache(name: String, thumbnailPixelSize: Int = 300, diskSizeLimit: Int64? = nil) -> ArtworkCache {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("artwork-\(name)-\(UUID().uuidString)", isDirectory: true)
        return ArtworkCache(
            directory: directory,
            thumbnailPixelSize: thumbnailPixelSize,
            diskSizeLimit: diskSizeLimit)
    }

    private func pixelDimensions(of jpegData: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(jpegData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return (image.width, image.height)
    }

    func testContentHashIsDeterministicAndDistinct() {
        let first = ArtworkCache.contentHash(for: Data("cover-a".utf8))
        let second = ArtworkCache.contentHash(for: Data("cover-a".utf8))
        let third = ArtworkCache.contentHash(for: Data("cover-b".utf8))
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, third)
        XCTAssertEqual(first.count, 64)
    }

    func testStoreAndReadRoundTrip() async throws {
        let cache = makeCache(name: "roundtrip")
        let data = makeJPEG(width: 64, height: 64)
        let hash = try await cache.storeArtwork(data)

        let image = await cache.image(forHash: hash)
        XCTAssertNotNil(image)
        let original = await cache.originalData(forHash: hash)
        XCTAssertEqual(original, data)

        let missing = await cache.image(forHash: "nosuchhash")
        XCTAssertNil(missing)
    }

    func testStoreUsesProvidedHashWhenGiven() async throws {
        let cache = makeCache(name: "provided")
        let hash = try await cache.storeArtwork(makeJPEG(width: 32, height: 32), hash: "abc123")
        XCTAssertEqual(hash, "abc123")
        let original = await cache.originalData(forHash: "abc123")
        XCTAssertNotNil(original)
    }

    func testThumbnailIsDownscaled() async throws {
        let cache = makeCache(name: "thumb", thumbnailPixelSize: 120)
        let hash = try await cache.storeArtwork(makeJPEG(width: 600, height: 600))

        let thumbnail = await cache.image(forHash: hash)
        XCTAssertNotNil(thumbnail)
        let original = await cache.originalData(forHash: hash)
        let dimensions = try XCTUnwrap(original).flatMap(pixelDimensions(of:))
        XCTAssertNotNil(dimensions)
        XCTAssertEqual(dimensions?.width, 600)
        XCTAssertEqual(dimensions?.height, 600)

        // The stored thumbnail must respect the configured pixel bound.
        let storedThumbnail = await cache.thumbnailDataForTest(hash: hash)
        let thumbDimensions = try XCTUnwrap(pixelDimensions(of: try XCTUnwrap(storedThumbnail)))
        XCTAssertLessThanOrEqual(thumbDimensions.width, 120)
        XCTAssertLessThanOrEqual(thumbDimensions.height, 120)
    }

    func testClearAllEmptiesCache() async throws {
        let cache = makeCache(name: "clear")
        let hash = try await cache.storeArtwork(makeJPEG(width: 48, height: 48))
        var size = await cache.totalDiskSize()
        XCTAssertGreaterThan(size, 0)

        await cache.clearAll()
        size = await cache.totalDiskSize()
        XCTAssertEqual(size, 0)
        let image = await cache.image(forHash: hash)
        XCTAssertNil(image)
    }

    func testRemoveArtworkDeletesEntry() async throws {
        let cache = makeCache(name: "remove")
        let hash = try await cache.storeArtwork(makeJPEG(width: 48, height: 48))
        await cache.removeArtwork(hash: hash)
        let size = await cache.totalDiskSize()
        XCTAssertEqual(size, 0)
        let original = await cache.originalData(forHash: hash)
        XCTAssertNil(original)
    }

    func testLRUEvictionRemovesOldestEntry() async throws {
        let cache = makeCache(name: "lru")
        let hashA = try await cache.storeArtwork(makeJPEG(width: 100, height: 100, hue: 10))
        let hashB = try await cache.storeArtwork(makeJPEG(width: 100, height: 100, hue: 100))
        let hashC = try await cache.storeArtwork(makeJPEG(width: 100, height: 100, hue: 200))

        // Force deterministic recency: A oldest, B middle, C newest.
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        await cache.setTestModificationDates(
            hash: hashA, date: base)
        await cache.setTestModificationDates(hash: hashB, date: base.addingTimeInterval(60))
        await cache.setTestModificationDates(hash: hashC, date: base.addingTimeInterval(120))

        let total = await cache.totalDiskSize()
        let sizeA = await cache.diskSize(forHash: hashA)
        await cache.enforceDiskLimit(total - sizeA)

        let remainingTotal = await cache.totalDiskSize()
        XCTAssertLessThanOrEqual(remainingTotal, total - sizeA)
        let originalA = await cache.originalData(forHash: hashA)
        XCTAssertNil(originalA, "Oldest entry must be evicted first")
        let originalB = await cache.originalData(forHash: hashB)
        XCTAssertNotNil(originalB)
        let originalC = await cache.originalData(forHash: hashC)
        XCTAssertNotNil(originalC)
    }
}
