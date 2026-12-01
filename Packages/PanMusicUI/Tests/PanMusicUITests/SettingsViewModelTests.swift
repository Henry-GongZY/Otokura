import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud
@testable import PanMusicUI

@MainActor
final class SettingsViewModelTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var tempRoot: URL!
    private var appModel: AppModel!
    private var viewModel: SettingsViewModel!

    override func setUp() async throws {
        suiteName = "panmusic.settings.test.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("settings-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)

        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let chunkCache = ChunkCacheManager(directory: tempRoot.appendingPathComponent("chunks"))
        let proxy = LocalStreamingProxy(cache: chunkCache)
        let artworkCache = ArtworkCache(directory: tempRoot.appendingPathComponent("artwork"))
        let player = PlaybackCoordinator(engine: NativeAudioEngine(), repository: repository)
        let audioSession = AudioSessionCoordinator(system: NoOpAudioSessionSystem())
        let downloadManager = DownloadManager(
            repository: repository,
            destinationDirectory: tempRoot.appendingPathComponent("downloads"))

        appModel = AppModel(
            repository: repository,
            player: player,
            proxy: proxy,
            chunkCache: chunkCache,
            artworkCache: artworkCache,
            audioSession: audioSession,
            nowPlaying: NowPlayingBridge(),
            downloadManager: downloadManager)
        viewModel = SettingsViewModel(appModel: appModel, userDefaults: defaults)
    }

    override func tearDown() async throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
    }

    func testStorageStatsAndClearCachesPreservesOfflineDownloads() async throws {
        try await appModel.chunkCache.storeChunk(Data(repeating: 0xAA, count: 1024), fileHash: "abc", index: 0)
        try await appModel.artworkCache.storeArtwork(Data(repeating: 0xBB, count: 512), hash: "art1")
        let offlineFile = tempRoot.appendingPathComponent("downloads/offline.mp3")
        try Data(repeating: 0xCC, count: 2048).write(to: offlineFile)

        await viewModel.refreshStorageStats()
        XCTAssertEqual(viewModel.streamingCacheBytes, 1024)
        XCTAssertEqual(viewModel.artworkCacheBytes, 512)
        XCTAssertEqual(viewModel.offlineDownloadsBytes, 2048)
        XCTAssertEqual(viewModel.totalCacheBytes, 1536)

        await viewModel.clearAllCaches()
        XCTAssertEqual(viewModel.streamingCacheBytes, 0)
        XCTAssertEqual(viewModel.artworkCacheBytes, 0)
        XCTAssertEqual(viewModel.totalCacheBytes, 0)
        XCTAssertEqual(viewModel.offlineDownloadsBytes, 2048, "Offline downloads must remain untouched")
    }

    func testPreferencesPersistAcrossInstances() async {
        viewModel.cacheLimit = .fiveGB
        viewModel.wifiOnlyStreaming = true
        viewModel.wifiOnlyDownloads = false
        await viewModel.applyDefaultEQPreset(.jazz)

        let reloaded = SettingsViewModel(appModel: appModel, userDefaults: defaults)
        XCTAssertEqual(reloaded.cacheLimit, .fiveGB)
        XCTAssertTrue(reloaded.wifiOnlyStreaming)
        XCTAssertFalse(reloaded.wifiOnlyDownloads)
        XCTAssertEqual(reloaded.defaultEQPreset, .jazz)
    }
}
