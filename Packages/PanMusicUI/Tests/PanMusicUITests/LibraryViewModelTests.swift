import AVFAudio
import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud
@testable import PanMusicUI

@MainActor
final class LibraryViewModelTests: XCTestCase {
    private var appModel: AppModel!
    private var viewModel: LibraryViewModel!

    override func setUp() async throws {
        appModel = try AppModelFactory.makeInMemory()
        viewModel = LibraryViewModel(appModel: appModel)
    }

    /// Writes a small playable WAV used as a real track fixture.
    private func makePlayableFile() throws -> String {
        let format = try XCTUnwrap(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ui-track-\(UUID().uuidString).wav")
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = 44100
        try file.write(from: buffer)
        return url.path
    }

    private func seed() async throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let playablePath = try makePlayableFile()
        let tracks = [
            Track(title: "Nocturne", artist: "Chopin", album: "Nights", genre: "Classical",
                  durationSeconds: 100, fileName: "a.mp3", filePath: playablePath,
                  addedAt: base, lastPlayedAt: base.addingTimeInterval(900)),
            Track(title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", genre: "Pop",
                  durationSeconds: 200, fileName: "b.mp3", filePath: playablePath,
                  addedAt: base.addingTimeInterval(100)),
            Track(title: "Sonata", artist: "Beethoven", album: "Storm", genre: "Classical",
                  durationSeconds: 300, fileName: "c.flac", filePath: playablePath,
                  isFavorite: true, addedAt: base.addingTimeInterval(200)),
        ]
        try await appModel.repository.upsertTracks(tracks)
        try await appModel.repository.recordPlay(
            trackID: tracks[2].id,
            playedAt: Date(timeIntervalSince1970: 1_750_000_000))
    }

    func testLoadLibraryPopulatesSections() async throws {
        try await seed()
        await viewModel.loadLibrary()

        XCTAssertEqual(viewModel.allTracks.count, 3)
        XCTAssertEqual(viewModel.albums.count, 3)
        XCTAssertEqual(viewModel.artists.count, 3)
        XCTAssertEqual(viewModel.genres, ["Classical", "Pop"])
        XCTAssertEqual(viewModel.favorites.map { $0.title }, ["Sonata"])
        XCTAssertEqual(viewModel.recentlyAdded.first?.title, "Sonata")
        XCTAssertEqual(
            viewModel.recentlyPlayed.map { $0.title },
            ["Sonata", "Nocturne"],
            "Newest lastPlayedAt first")
    }

    func testDebouncedSearchPopulatesResults() async throws {
        try await seed()
        viewModel.searchQuery = "nocturne"

        // Before the debounce window elapses the results are not final yet.
        try await Task.sleep(nanoseconds: 50_000_000)

        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(viewModel.searchResults.map { $0.title }, ["Nocturne"])
        XCTAssertFalse(viewModel.isSearching)
    }

    func testDebouncedSearchSupportsChinese() async throws {
        try await seed()
        viewModel.searchQuery = "夜曲"
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(viewModel.searchResults.map { $0.title }, ["夜曲"])
    }

    func testClearingQueryResetsResults() async throws {
        try await seed()
        viewModel.searchQuery = "nocturne"
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(viewModel.searchResults.count, 1)

        viewModel.searchQuery = ""
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(viewModel.searchResults.isEmpty)
        XCTAssertFalse(viewModel.isSearching)
    }

    func testStaleQueriesAreCancelled() async throws {
        try await seed()
        viewModel.searchQuery = "sonata"
        try await Task.sleep(nanoseconds: 40_000_000)
        viewModel.searchQuery = "beethoven"
        try await Task.sleep(nanoseconds: 600_000_000)

        XCTAssertEqual(viewModel.searchResults.map { $0.title }, ["Sonata"])
        XCTAssertFalse(viewModel.isSearching)
    }

    func testPlaySetsQueueWithIndex() async throws {
        try await seed()
        await viewModel.loadLibrary()
        let list = viewModel.allTracks
        let target = try XCTUnwrap(list.first { $0.title == "夜曲" })

        await viewModel.play(target, in: list)

        XCTAssertEqual(appModel.player.queue.count, 3)
        XCTAssertEqual(appModel.player.currentTrack?.title, "夜曲")
        let playing = appModel.player.isPlaying
        XCTAssertTrue(playing)
    }

    func testToggleFavoritePersists() async throws {
        try await seed()
        await viewModel.loadLibrary()
        let track = try XCTUnwrap(viewModel.allTracks.first { $0.title == "Nocturne" })
        XCTAssertFalse(track.isFavorite)

        await viewModel.toggleFavorite(track)
        XCTAssertEqual(viewModel.favorites.map { $0.title }, ["Nocturne", "Sonata"])

        let refreshedOpt = try await appModel.repository.track(id: track.id)
        let refreshed = try XCTUnwrap(refreshedOpt)
        XCTAssertTrue(refreshed.isFavorite)
    }
}

/// Test factory assembling an in-memory AppModel.
@MainActor
enum AppModelFactory {
    static func makeInMemory() throws -> AppModel {
        let repository = GRDBLibraryRepository(database: try LibraryDatabase(inMemory: true))
        let chunkCache = ChunkCacheManager(
            directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("ui-chunks-\(UUID().uuidString)"))
        let proxy = LocalStreamingProxy(cache: chunkCache)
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
}
