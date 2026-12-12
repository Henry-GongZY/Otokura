import Foundation
import PanMusicAudio
import PanMusicCloud
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicUI

@MainActor
final class AppModelIntentTests: XCTestCase {
    private func makeAppModel() async throws -> AppModel {
        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let chunkCache = ChunkCacheManager(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("intent-chunks-\(UUID().uuidString)")
        )
        let proxy = LocalStreamingProxy(cache: chunkCache)
        try await proxy.start()
        let artworkCache = ArtworkCache(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("intent-artwork-\(UUID().uuidString)")
        )
        let player = PlaybackCoordinator(
            engine: StubIntentAudioEngine(),
            repository: repository
        )
        return AppModel(
            repository: repository,
            player: player,
            proxy: proxy,
            chunkCache: chunkCache,
            artworkCache: artworkCache,
            audioSession: AudioSessionCoordinator(system: NoOpAudioSessionSystem()),
            nowPlaying: NowPlayingBridge(),
            downloadManager: DownloadManager(
                repository: repository,
                destinationDirectory: FileManager.default.temporaryDirectory
                    .appendingPathComponent("intent-downloads-\(UUID().uuidString)")
            )
        )
    }

    func testSiriAndWidgetCommandsDriveAppModelAndUpdateWidgetStore() async throws {
        let suite = "com.panmusic.uitests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WidgetPlaybackStore(userDefaults: defaults)
        let dispatcher = PlaybackIntentDispatcher(store: store)
        let appModel = try await makeAppModel()

        let favTrack = Track(
            title: "Favorite Lossless",
            artist: "Clara",
            quality: AudioQualityInfo(format: .flac, sampleRateHz: 96_000, bitDepth: 24),
            fileName: "fav.flac",
            filePath: "/local/fav.flac",
            isFavorite: true
        )
        let otherTrack = Track(
            title: "Second Song",
            artist: "Lee",
            quality: AudioQualityInfo(format: .mp3),
            fileName: "second.mp3",
            filePath: "/local/second.mp3",
            isFavorite: false
        )
        try await appModel.repository.upsertTracks([favTrack, otherTrack])

        await appModel.bindSystemIntegrations(dispatcher: dispatcher, widgetStore: store)

        // 1. Play Favorites
        let favOutcome = await dispatcher.dispatch(.playFavorites)
        XCTAssertTrue(favOutcome.succeeded)
        XCTAssertEqual(appModel.player.currentTrack?.id, favTrack.id)
        XCTAssertTrue(appModel.player.isPlaying)
        XCTAssertEqual(store.loadState().title, "Favorite Lossless")
        XCTAssertEqual(store.loadState().formatLabel, "FLAC 24-bit")
        XCTAssertTrue(store.loadState().isPlaying)

        // 2. Shuffle Library & Next/Previous
        let shuffleOutcome = await dispatcher.dispatch(.shuffleLibrary)
        XCTAssertTrue(shuffleOutcome.succeeded)
        XCTAssertEqual(appModel.player.queue.count, 2)

        _ = await dispatcher.dispatch(.nextTrack)
        let afterNext = appModel.player.currentIndex
        XCTAssertEqual(afterNext, 1)

        // 3. Toggle Play/Pause & Sleep Timer
        let pauseOutcome = await dispatcher.dispatch(.togglePlayPause)
        XCTAssertTrue(pauseOutcome.succeeded)
        XCTAssertFalse(appModel.player.isPlaying)
        XCTAssertFalse(store.loadState().isPlaying)

        let timerOutcome = await dispatcher.dispatch(.setSleepTimer(minutes: 20))
        XCTAssertTrue(timerOutcome.succeeded)
        XCTAssertNotNil(appModel.player.sleepTimerEndDate)

        let cancelTimerOutcome = await dispatcher.dispatch(.setSleepTimer(minutes: 0))
        XCTAssertTrue(cancelTimerOutcome.succeeded)
        XCTAssertNil(appModel.player.sleepTimerEndDate)
    }
}

private actor StubIntentAudioEngine: AudioEngineProtocol {
    private var status: PlaybackStatus = .idle
    private var position: Double = 0
    private var duration: Double = 180
    private var rate: Float = 1.0
    private var volume: Float = 1.0
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?

    func load(url: URL) async throws {
        status = .stopped
        position = 0
    }

    func play() async throws { status = .playing }
    func pause() async { status = .paused }
    func stop() async { status = .stopped; position = 0 }
    func seek(to seconds: Double) async throws { position = seconds }
    func setRate(_ rate: Float) async throws { self.rate = rate }
    func setVolume(_ volume: Float) async throws { self.volume = volume }
    func setEQGain(bandIndex: Int, gainDecibels: Float) async throws {}
    func applyEQPreset(_ preset: EQPreset) async throws {}

    func currentSnapshot() async -> PlaybackSnapshot {
        PlaybackSnapshot(
            status: status,
            currentTimeSeconds: position,
            durationSeconds: duration,
            rate: rate,
            volume: volume
        )
    }

    func snapshotStream() async -> AsyncStream<PlaybackSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackSnapshot.self)
        self.continuation = continuation
        continuation.yield(await currentSnapshot())
        return stream
    }

    var currentTimeSeconds: Double { position }
    var durationSeconds: Double { duration }
}
