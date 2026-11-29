import XCTest
import PanMusicCore
@testable import PanMusicCloud

final class CloudLibraryScannerTests: XCTestCase {
    func testScanIngestsAudioFilesRecursively() async throws {
        let provider = MockCloudProvider(files: [
            "/dav/Music/Album One/夜曲.mp3": "a",
            "/dav/Music/Album One/晴天.flac": "b",
            "/dav/Music/notes.txt": "c",
            "/dav/cover.png": "d",
            "/dav/root-song.m4a": "e",
        ])
        provider.seedDirectory("/dav/Music")
        let repository = MockLibraryRepository()
        let scanner = CloudLibraryScanner(repository: repository)

        let summary = try await scanner.scan(
            provider: provider,
            accountID: provider.account.id,
            rootPath: "/dav")

        XCTAssertEqual(summary.scanned, 7, "Music dir, Album One dir, 4 files, cover.png, root file")
        XCTAssertEqual(summary.added, 3, "Only audio files are ingested")
        XCTAssertEqual(summary.skipped, 0)

        let tracks = await repository.allStoredTracks
        let paths = Set(tracks.compactMap { $0.cloudPath })
        XCTAssertEqual(paths, Set([
            "/dav/Music/Album One/夜曲.mp3",
            "/dav/Music/Album One/晴天.flac",
            "/dav/root-song.m4a",
        ]))
        let chinese = try XCTUnwrap(tracks.first { $0.title == "夜曲" })
        XCTAssertEqual(chinese.cloudAccountID, provider.account.id)
        XCTAssertEqual(chinese.quality?.format, .mp3)
        XCTAssertEqual(chinese.fileName, "夜曲.mp3")
    }

    func testRescanSkipsExistingTracks() async throws {
        let provider = MockCloudProvider(files: [
            "/dav/a.mp3": "a",
            "/dav/b.mp3": "b",
        ])
        let repository = MockLibraryRepository()
        let scanner = CloudLibraryScanner(repository: repository)

        let first = try await scanner.scan(provider: provider, accountID: provider.account.id)
        XCTAssertEqual(first.added, 2)

        let second = try await scanner.scan(provider: provider, accountID: provider.account.id)
        XCTAssertEqual(second.added, 0, "Incremental rescan must deduplicate")
        XCTAssertEqual(second.skipped, 2)

        let tracks = await repository.allStoredTracks
        XCTAssertEqual(tracks.count, 2, "No duplicate rows after rescan")
    }

    func testScanAccountsAreIndependent() async throws {
        let provider = MockCloudProvider(files: ["/dav/shared.mp3": "x"])
        let repository = MockLibraryRepository()
        let scanner = CloudLibraryScanner(repository: repository)
        let otherAccount = UUID()

        _ = try await scanner.scan(provider: provider, accountID: provider.account.id)
        let second = try await scanner.scan(provider: provider, accountID: otherAccount)
        XCTAssertEqual(second.added, 1, "Same path under another account is a new track")

        let tracks = await repository.allStoredTracks
        XCTAssertEqual(tracks.count, 2)
    }

    func testScanWithoutExtensionIsSkipped() async throws {
        let provider = MockCloudProvider(files: ["/dav/noextension": "x"])
        let repository = MockLibraryRepository()
        let scanner = CloudLibraryScanner(repository: repository)

        let summary = try await scanner.scan(provider: provider, accountID: provider.account.id)
        XCTAssertEqual(summary.added, 0)
        let stored = await repository.allStoredTracks
        XCTAssertEqual(stored.count, 0)
    }
}
