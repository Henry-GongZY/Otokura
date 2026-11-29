import XCTest
import PanMusicCore
@testable import PanMusicAudio

final class ChunkCacheManagerTests: XCTestCase {
    private func makeManager() throws -> (ChunkCacheManager, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chunks-\(UUID().uuidString)", isDirectory: true)
        return (ChunkCacheManager(directory: directory), directory)
    }

    func testStoreAndReadChunkRoundTrip() async throws {
        let (manager, _) = try makeManager()
        let payload = Data((0..<4096).map { UInt8($0 % 251) })
        try await manager.storeChunk(payload, fileHash: "abc", index: 3)

        let cached = await manager.cachedChunk(fileHash: "abc", index: 3)
        XCTAssertEqual(cached, payload)

        let missing = await manager.cachedChunk(fileHash: "abc", index: 4)
        XCTAssertNil(missing)
    }

    func testFileHashIsDeterministic() {
        let first = ChunkCacheManager.fileHash(for: "/dav/song.mp3")
        let second = ChunkCacheManager.fileHash(for: "/dav/song.mp3")
        let other = ChunkCacheManager.fileHash(for: "/dav/other.mp3")
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, other)
        XCTAssertEqual(first.count, 64)
    }

    func testTotalSizeAccountsForStoredChunks() async throws {
        let (manager, _) = try makeManager()
        let payload = Data(repeating: 7, count: 1000)
        try await manager.storeChunk(payload, fileHash: "h1", index: 0)
        try await manager.storeChunk(payload, fileHash: "h1", index: 1)
        try await manager.storeChunk(payload, fileHash: "h2", index: 0)

        let total = await manager.totalSize()
        XCTAssertEqual(total, 3000)
    }

    func testClearFileOnlyRemovesThatFile() async throws {
        let (manager, _) = try makeManager()
        try await manager.storeChunk(Data([1]), fileHash: "h1", index: 0)
        try await manager.storeChunk(Data([2]), fileHash: "h2", index: 0)

        await manager.clearFile(fileHash: "h1")

        let hashOne = await manager.cachedChunk(fileHash: "h1", index: 0)
        XCTAssertNil(hashOne)
        let hashTwo = await manager.cachedChunk(fileHash: "h2", index: 0)
        XCTAssertEqual(hashTwo, Data([2]))
    }

    func testClearAllEmptiesCache() async throws {
        let (manager, _) = try makeManager()
        try await manager.storeChunk(Data([1]), fileHash: "h1", index: 0)
        await manager.clearAll()
        let total = await manager.totalSize()
        XCTAssertEqual(total, 0)
    }

    func testChunksPersistAcrossManagerReopen() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("chunks-\(UUID().uuidString)", isDirectory: true)
        let payload = Data(repeating: 9, count: 2048)

        let first = ChunkCacheManager(directory: directory)
        try await first.storeChunk(payload, fileHash: "persist", index: 2)

        let reopened = ChunkCacheManager(directory: directory)
        let cached = await reopened.cachedChunk(fileHash: "persist", index: 2)
        XCTAssertEqual(cached, payload)
    }
}
