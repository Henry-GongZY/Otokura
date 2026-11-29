import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud
@testable import PanMusicUI

@MainActor
final class AppModelTests: XCTestCase {
    private func makeAppModel() async throws -> AppModel {
        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let chunkCache = ChunkCacheManager(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("ui-chunks-\(UUID().uuidString)"))
        let proxy = LocalStreamingProxy(cache: chunkCache)
        try await proxy.start()
        let artworkCache = ArtworkCache(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("ui-artwork-\(UUID().uuidString)"))
        let player = PlaybackCoordinator(
            engine: NativeAudioEngine(),
            repository: repository)
        let audioSession = AudioSessionCoordinator(system: NoOpAudioSessionSystem())
        return AppModel(
            repository: repository,
            player: player,
            proxy: proxy,
            chunkCache: chunkCache,
            artworkCache: artworkCache,
            audioSession: audioSession,
            nowPlaying: NowPlayingBridge(),
            downloadManager: DownloadManager(
                repository: repository,
                destinationDirectory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("ui-downloads-\(UUID().uuidString)")))
    }

    func testMountAndUnmountProviders() async throws {
        let appModel = try await makeAppModel()
        let provider = FileProviderStub()
        appModel.mount(provider: provider)

        let mounted = await appModel.mountedProviders[provider.account.id]
        XCTAssertNotNil(mounted)

        appModel.unmount(accountID: provider.account.id)
        let afterUnmount = await appModel.mountedProviders[provider.account.id]
        XCTAssertNil(afterUnmount)
    }

    func testAccentColorCachingPerArtworkHash() async throws {
        let appModel = try await makeAppModel()
        // No artwork stored: returns nil twice without crashing.
        let first = await appModel.accentColor(forArtworkHash: "missing-hash")
        let second = await appModel.accentColor(forArtworkHash: "missing-hash")
        XCTAssertNil(first)
        XCTAssertNil(second)
    }

    func testPlayerIsWiredToRepository() async throws {
        let appModel = try await makeAppModel()
        let track = Track(title: "Wired", fileName: "wired.mp3", filePath: "/local/wired.mp3")
        try await appModel.repository.upsert(track: track)
        await appModel.player.setQueue([track])
        XCTAssertEqual(appModel.player.queue.count, 1)
        // No provider mounted: remote-only resolution yields nil for a
        // track without filePath; the file track resolves to a file URL.
        await appModel.player.play(at: 0)
        XCTAssertEqual(appModel.player.currentTrack?.title, "Wired")
    }
}

/// Minimal local provider stub for AppModel mount tests.
final class FileProviderStub: CloudProviderProtocol, @unchecked Sendable {
    let account = CloudAccount(providerType: .localFiles, displayName: "Stub")

    func testConnection() async throws {}

    func listDirectory(at path: String) async throws -> [CloudItem] { [] }

    func fileInfo(at path: String) async throws -> CloudFileInfo {
        CloudFileInfo(path: path, sizeBytes: 0, modificationDate: nil, supportsByteRanges: true)
    }

    func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        Data()
    }

    func downloadFile(at path: String, to destinationURL: URL) async throws {}

    func createDirectory(at path: String) async throws {}

    func deleteItem(at path: String) async throws {}

    func moveItem(from sourcePath: String, to destinationPath: String) async throws {}
}
