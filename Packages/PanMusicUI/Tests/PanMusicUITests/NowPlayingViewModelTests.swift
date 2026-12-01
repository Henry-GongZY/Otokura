import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
@testable import PanMusicUI

@MainActor
final class NowPlayingViewModelTests: XCTestCase {
    private var appModel: AppModel!
    private var viewModel: NowPlayingViewModel!
    private var tempDir: URL!

    override func setUp() async throws {
        appModel = try AppModelFactory.makeInMemory()
        viewModel = NowPlayingViewModel(appModel: appModel)
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nowplaying-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testQualityBadgeFormatting() {
        let lossless = Track(
            title: "Hi-Res",
            quality: AudioQualityInfo(format: .flac, sampleRateHz: 96_000, bitDepth: 24),
            fileName: "hi.flac")
        XCTAssertEqual(viewModel.qualityBadgeText(for: lossless), "FLAC · 24-bit / 96kHz")

        let lossy = Track(
            title: "Lossy",
            quality: AudioQualityInfo(format: .mp3, bitrateKbps: 320),
            fileName: "song.mp3")
        XCTAssertEqual(viewModel.qualityBadgeText(for: lossy), "MP3 · 320 kbps")
    }

    func testSidecarLRCLoadingSyncAndSeek() async throws {
        let engine = StubSeekAudioEngine()
        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let player = PlaybackCoordinator(engine: engine, repository: repository)
        let customAppModel = AppModel(
            repository: repository,
            player: player,
            proxy: appModel.proxy,
            chunkCache: appModel.chunkCache,
            artworkCache: appModel.artworkCache,
            audioSession: appModel.audioSession,
            nowPlaying: appModel.nowPlaying,
            downloadManager: appModel.downloadManager)
        let customVM = NowPlayingViewModel(appModel: customAppModel)

        let lrcURL = tempDir.appendingPathComponent("demo.lrc")
        let audioURL = tempDir.appendingPathComponent("demo.mp3")
        try Data("audio".utf8).write(to: audioURL)
        try "[00:05.00]First line\n[00:12.50]Second line".write(
            to: lrcURL, atomically: true, encoding: .utf8)

        let track = Track(title: "Demo", fileName: "demo.mp3", filePath: audioURL.path)
        await player.setQueue([track], startIndex: 0)
        await customVM.refreshForCurrentTrack()

        let lyrics = try XCTUnwrap(customVM.lyricsContent)
        XCTAssertEqual(lyrics.lines.count, 2)
        XCTAssertNil(customVM.activeLyricIndex(at: 2.0))
        XCTAssertEqual(customVM.activeLyricIndex(at: 7.0), 0)
        XCTAssertEqual(customVM.activeLyricIndex(at: 13.0), 1)

        await customVM.seekToLyric(lyrics.lines[1])
        let recordedSeek = await engine.lastSeekSeconds
        XCTAssertEqual(recordedSeek ?? 0, 12.5, accuracy: 0.01)
    }

    func testTenBandEQPresetAndCustomBandUpdate() async {
        XCTAssertEqual(viewModel.bandGains.count, EQPreset.bandCount)

        await viewModel.selectPreset(.rock)
        XCTAssertEqual(viewModel.selectedPresetKind, .rock)
        XCTAssertFalse(viewModel.isCustomEQ)
        XCTAssertEqual(viewModel.bandGains, EQPreset.builtIn(.rock).gains)

        await viewModel.updateBand(0, gain: 20.0)
        XCTAssertTrue(viewModel.isCustomEQ)
        XCTAssertEqual(viewModel.bandGains[0], EQPreset.gainRange.upperBound)

        await viewModel.resetEQ()
        XCTAssertEqual(viewModel.selectedPresetKind, .flat)
        XCTAssertFalse(viewModel.isCustomEQ)
        XCTAssertEqual(viewModel.bandGains, Array(repeating: 0, count: EQPreset.bandCount))
    }

    func testRateClampingAndSleepTimer() async {
        await viewModel.setRate(3.0)
        XCTAssertEqual(viewModel.currentRate, 2.0)

        await viewModel.setRate(0.2)
        XCTAssertEqual(viewModel.currentRate, 0.5)

        viewModel.startSleepTimer(minutes: 15)
        XCTAssertNotNil(appModel.player.sleepTimerEndDate)
        viewModel.cancelSleepTimer()
        XCTAssertNil(appModel.player.sleepTimerEndDate)
    }

    func testTimeFormatting() {
        XCTAssertEqual(NowPlayingViewModel.formatTime(0), "0:00")
        XCTAssertEqual(NowPlayingViewModel.formatTime(65), "1:05")
        XCTAssertEqual(NowPlayingViewModel.formatTime(.nan), "0:00")
    }
}

private actor StubSeekAudioEngine: AudioEngineProtocol {
    private(set) var lastSeekSeconds: Double?
    private var snapshot = PlaybackSnapshot(status: .stopped, durationSeconds: 120)

    func load(url: URL) async throws {
        snapshot.status = .paused
        snapshot.durationSeconds = 120
    }

    func play() async throws { snapshot.status = .playing }
    func pause() async { snapshot.status = .paused }
    func stop() async { snapshot.status = .stopped }

    func seek(to seconds: Double) async throws {
        lastSeekSeconds = seconds
        snapshot.currentTimeSeconds = seconds
    }

    func setRate(_ rate: Float) async throws { snapshot.rate = rate }
    func setVolume(_ volume: Float) async throws { snapshot.volume = volume }
    func setEQGain(bandIndex: Int, gainDecibels: Float) async throws {}
    func applyEQPreset(_ preset: EQPreset) async throws {}
    func currentSnapshot() async -> PlaybackSnapshot { snapshot }
    func snapshotStream() async -> AsyncStream<PlaybackSnapshot> {
        AsyncStream { $0.finish() }
    }
    var currentTimeSeconds: Double { snapshot.currentTimeSeconds }
    var durationSeconds: Double { snapshot.durationSeconds }
}
