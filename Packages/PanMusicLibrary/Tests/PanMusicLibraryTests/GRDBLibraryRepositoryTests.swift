import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class GRDBLibraryRepositoryTests: XCTestCase {
    private func makeRepository() throws -> GRDBLibraryRepository {
        let database = try LibraryDatabase(inMemory: true)
        return GRDBLibraryRepository(database: database)
    }

    private func makeTrack(
        title: String,
        artist: String?,
        album: String?,
        genre: String?,
        trackNumber: Int? = nil,
        addedAt: Date,
        lastPlayedAt: Date? = nil,
        isFavorite: Bool = false,
        duration: Double = 100
    ) -> Track {
        Track(
            title: title,
            artist: artist,
            album: album,
            genre: genre,
            trackNumber: trackNumber,
            durationSeconds: duration,
            fileName: "\(title).mp3",
            filePath: "/local/\(title).mp3",
            isFavorite: isFavorite,
            addedAt: addedAt,
            lastPlayedAt: lastPlayedAt)
    }

    private func seedTracks(_ repository: GRDBLibraryRepository) async throws {
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let tracks = [
            makeTrack(
                title: "Prelude", artist: "Mozart", album: "Early Works", genre: "Classical",
                trackNumber: 1, addedAt: base),
            makeTrack(
                title: "Fugue", artist: "Mozart", album: "Early Works", genre: "Classical",
                trackNumber: 2, addedAt: base.addingTimeInterval(100), duration: 200),
            makeTrack(
                title: "Sonata", artist: "Beethoven", album: "Storm", genre: "Classical",
                trackNumber: 1, addedAt: base.addingTimeInterval(200), lastPlayedAt: base.addingTimeInterval(900)),
            makeTrack(
                title: "Nocturne", artist: "Chopin", album: "Nights", genre: "Romantic",
                trackNumber: 1, addedAt: base.addingTimeInterval(300), isFavorite: true),
            makeTrack(
                title: "Loose File", artist: "Indie", album: nil, genre: nil,
                addedAt: base.addingTimeInterval(400)),
        ]
        try await repository.upsertTracks(tracks)
    }

    func testAlbumAggregations() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)

        let albums = try await repository.albums()
        XCTAssertEqual(albums.count, 3, "Loose tracks without album are excluded")
        XCTAssertEqual(albums.first?.artist, "Beethoven")

        let earlyWorks = albums.first { $0.title == "Early Works" }
        let early = try XCTUnwrap(earlyWorks)
        XCTAssertEqual(early.trackCount, 2)
        XCTAssertEqual(early.totalDurationSeconds, 300, accuracy: 1e-6)
        XCTAssertEqual(early.genre, "Classical")
        XCTAssertEqual(early.id, LibraryDatabase.albumID(artist: "Mozart", title: "Early Works"))

        let albumTracks = try await repository.tracks(inAlbum: "Early Works", byArtist: "Mozart")
        XCTAssertEqual(albumTracks.map { $0.title }, ["Prelude", "Fugue"])
    }

    func testArtistAndGenreAggregations() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)

        let artists = try await repository.artists()
        XCTAssertEqual(artists.map { $0.name }, ["Beethoven", "Chopin", "Indie", "Mozart"])
        let mozart = try XCTUnwrap(artists.first { $0.name == "Mozart" })
        XCTAssertEqual(mozart.albumCount, 1)
        XCTAssertEqual(mozart.trackCount, 2)

        let genres = try await repository.genres()
        XCTAssertEqual(genres, ["Classical", "Romantic"])

        let romantic = try await repository.tracks(inGenre: "Romantic")
        XCTAssertEqual(romantic.map { $0.title }, ["Nocturne"])
    }

    func testCuratedTrackLists() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)

        let recentAdded = try await repository.recentlyAddedTracks(limit: 2)
        XCTAssertEqual(recentAdded.map { $0.title }, ["Loose File", "Nocturne"])

        let recentPlayed = try await repository.recentlyPlayedTracks(limit: 5)
        XCTAssertEqual(recentPlayed.map { $0.title }, ["Sonata"])

        let favorites = try await repository.favoriteTracks()
        XCTAssertEqual(favorites.map { $0.title }, ["Nocturne"])

        let byArtist = try await repository.tracks(byArtist: "Mozart")
        XCTAssertEqual(byArtist.count, 2)
    }

    func testPlaylistManagementFlow() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)

        let playlist = try await repository.createPlaylist(name: "Focus")
        let smart = try await repository.createSmartPlaylist(name: "Top", ruleJSON: #"{"minPlays":3}"#)
        XCTAssertTrue(smart.isSmart)

        let allTracks = try await repository.allTracks()
        for track in allTracks.prefix(3) {
            try await repository.addTrack(trackID: track.id, toPlaylist: playlist.id)
        }
        var items = try await repository.playlistTracks(playlistID: playlist.id)
        XCTAssertEqual(items.count, 3)

        let originalLastTitle = items.last?.title
        try await repository.reorderPlaylistTracks(
            playlistID: playlist.id,
            orderedTrackIDs: items.reversed().map { $0.id })
        items = try await repository.playlistTracks(playlistID: playlist.id)
        XCTAssertEqual(items.first?.title, originalLastTitle, "Reversed order moves last to front")

        try await repository.removeTrack(trackID: items[0].id, fromPlaylist: playlist.id)
        items = try await repository.playlistTracks(playlistID: playlist.id)
        XCTAssertEqual(items.count, 2)

        try await repository.deletePlaylist(id: playlist.id)
        let playlists = try await repository.playlists()
        XCTAssertEqual(playlists.count, 1)
        XCTAssertEqual(playlists.first?.id, smart.id)
    }

    func testRecordPlayUpdatesCountersAndHistory() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)
        let allTracks = try await repository.allTracks()
        let track = try XCTUnwrap(allTracks.first)

        try await repository.recordPlay(trackID: track.id, playedAt: Date(timeIntervalSince1970: 1_800_000_000))
        try await repository.recordPlay(trackID: track.id, playedAt: Date(timeIntervalSince1970: 1_800_000_100))

        let refreshedOpt = try await repository.track(id: track.id)
        let refreshed = try XCTUnwrap(refreshedOpt)
        XCTAssertEqual(refreshed.playCount, 2)
        let history = try await repository.playHistory(limit: 5)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.trackID, track.id)
    }

    func testFavoriteAndResumePositionUpdates() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)
        let allTracks = try await repository.allTracks()
        let track = try XCTUnwrap(allTracks.first)

        try await repository.setFavorite(trackID: track.id, isFavorite: true)
        try await repository.updateResumePosition(trackID: track.id, seconds: 45.5)

        let refreshedOpt = try await repository.track(id: track.id)
        let refreshed = try XCTUnwrap(refreshedOpt)
        XCTAssertTrue(refreshed.isFavorite)
        XCTAssertEqual(refreshed.resumePositionSeconds, 45.5)
    }

    func testSearchThroughRepository() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)

        let hits = try await repository.searchTracks(query: "nocturne")
        XCTAssertEqual(hits.map { $0.title }, ["Nocturne"])
    }

    func testDownloadTaskAccountAndEQManagement() async throws {
        let repository = try makeRepository()

        let account = CloudAccount(providerType: .webDAV, displayName: "NAS")
        try await repository.upsert(cloudAccount: account)
        let accounts = try await repository.cloudAccounts()
        XCTAssertEqual(accounts.count, 1)

        let task = DownloadTask(
            cloudAccountID: account.id,
            remotePath: "/song.flac",
            fileName: "song.flac",
            totalBytes: 1024)
        try await repository.upsert(downloadTask: task)
        let storedOpt = try await repository.downloadTask(id: task.id)
        var stored = try XCTUnwrap(storedOpt)
        XCTAssertEqual(stored.state, .pending)
        stored.state = .completed
        stored.destinationFilePath = "/local/song.flac"
        try await repository.upsert(downloadTask: stored)
        let tasks = try await repository.downloadTasks()
        XCTAssertEqual(tasks.first?.state, .completed)

        let preset = try EQPreset(name: "Late Night", gains: [Float](repeating: -2, count: 10))
        try await repository.upsert(eqPreset: preset)
        try await repository.upsert(eqPreset: EQPreset.builtIn(.vocalBoost))
        let presets = try await repository.eqPresets()
        XCTAssertEqual(presets.count, 2)
        XCTAssertEqual(presets.first?.name, "vocalBoost", "Built-ins sort first")

        try await repository.deleteEQPreset(id: preset.id)
        try await repository.deleteDownloadTask(id: task.id)
        try await repository.deleteCloudAccount(id: account.id)
        let remainingPresets = try await repository.eqPresets()
        let remainingTasks = try await repository.downloadTasks()
        let remainingAccounts = try await repository.cloudAccounts()
        XCTAssertEqual(remainingPresets.count, 1)
        XCTAssertEqual(remainingTasks.count, 0)
        XCTAssertEqual(remainingAccounts.count, 0)
    }

    func testDeleteTrackRemovesItEverywhere() async throws {
        let repository = try makeRepository()
        try await seedTracks(repository)
        let allTracks = try await repository.allTracks()
        let track = try XCTUnwrap(allTracks.first { $0.title == "Prelude" })

        let playlist = try await repository.createPlaylist(name: "Mix")
        try await repository.addTrack(trackID: track.id, toPlaylist: playlist.id)
        try await repository.recordPlay(trackID: track.id, playedAt: Date())

        try await repository.deleteTrack(id: track.id)

        let remaining = try await repository.allTracks()
        XCTAssertFalse(remaining.contains { $0.title == "Prelude" })
        let playlistItems = try await repository.playlistTracks(playlistID: playlist.id)
        XCTAssertTrue(playlistItems.isEmpty)
        let albums = try await repository.albums()
        XCTAssertFalse(albums.contains { $0.title == "Early Works" && $0.trackCount == 2 })
        let earlyWorks = albums.first { $0.title == "Early Works" }
        XCTAssertEqual(earlyWorks?.trackCount, 1)
    }
}
