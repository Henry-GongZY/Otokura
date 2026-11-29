import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class TrackStorageTests: XCTestCase {
    private func makeDatabase() throws -> LibraryDatabase {
        try LibraryDatabase(inMemory: true)
    }

    private func makeTrack(
        title: String = "Nocturne",
        artist: String? = "Chopin",
        album: String? = "Night Works",
        fileName: String = "nocturne.flac",
        format: AudioFormat = .flac
    ) -> Track {
        Track(
            title: title,
            artist: artist,
            album: album,
            genre: "Classical",
            trackNumber: 2,
            discNumber: 1,
            year: 2001,
            durationSeconds: 245.5,
            quality: AudioQualityInfo(
                format: format, sampleRateHz: 44100, bitDepth: 16, bitrateKbps: 900, channelCount: 2),
            fileName: fileName,
            filePath: "/local/\(fileName)",
            fileSizeBytes: 12_345_678,
            isFavorite: false,
            addedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
    }

    func testUpsertAndFetchRoundTrip() async throws {
        let database = try makeDatabase()
        let track = makeTrack()
        try await database.upsertTrack(track)

        let fetchedOpt = try await database.fetchTrack(id: track.id)
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched, track)
        XCTAssertEqual(fetched.quality?.format, .flac)
        XCTAssertEqual(fetched.quality?.bitDepth, 16)
        let count = try await database.trackCount()
        XCTAssertEqual(count, 1)
    }

    func testUpsertTwiceDoesNotDuplicate() async throws {
        let database = try makeDatabase()
        let track = makeTrack()
        try await database.upsertTrack(track)
        var edited = track
        edited.title = "Nocturne Op.9"
        try await database.upsertTrack(edited)

        let count = try await database.trackCount()
        XCTAssertEqual(count, 1)
        let fetchedOpt = try await database.fetchTrack(id: track.id)
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched.title, "Nocturne Op.9")
    }

    func testBatchUpsert() async throws {
        let database = try makeDatabase()
        let tracks = (0..<10).map {
            makeTrack(title: "Song \($0)", fileName: "song\($0).mp3", format: .mp3)
        }
        try await database.upsertTracks(tracks)
        let count = try await database.trackCount()
        XCTAssertEqual(count, 10)
    }

    func testDeleteRemovesRowAndFTSContent() async throws {
        let database = try makeDatabase()
        let track = makeTrack()
        try await database.upsertTrack(track)
        let ftsBefore = try await database.fullTextRowCount()
        XCTAssertEqual(ftsBefore, 1)

        let deleted = try await database.deleteTrack(id: track.id)
        XCTAssertTrue(deleted)
        let count = try await database.trackCount()
        XCTAssertEqual(count, 0)
        let ftsAfter = try await database.fullTextRowCount()
        XCTAssertEqual(ftsAfter, 0)

        let secondDelete = try await database.deleteTrack(id: track.id)
        XCTAssertFalse(secondDelete)
    }

    func testSearchMatchesTitleArtistAlbumAndPrefix() async throws {
        let database = try makeDatabase()
        let tracks = [
            makeTrack(title: "Moonlight Sonata", artist: "Beethoven", album: "Classics"),
            makeTrack(title: "Nocturne", artist: "Chopin", album: "Night Works"),
            makeTrack(title: "Clair de Lune", artist: "Debussy", album: "Moonlight"),
        ]
        try await database.upsertTracks(tracks)

        let byTitle = try await database.searchTracks(query: "nocturne")
        XCTAssertEqual(byTitle.map { $0.title }, ["Nocturne"])

        let byArtist = try await database.searchTracks(query: "chopin")
        XCTAssertEqual(byArtist.map { $0.title }, ["Nocturne"])

        let byAlbum = try await database.searchTracks(query: "moonlight")
        XCTAssertTrue(byAlbum.contains { $0.title == "Moonlight Sonata" })
        XCTAssertTrue(byAlbum.contains { $0.title == "Clair de Lune" })

        let byPrefix = try await database.searchTracks(query: "moon")
        XCTAssertEqual(byPrefix.count, 2)
    }

    func testSearchSupportsChineseAndMultiWord() async throws {
        let database = try makeDatabase()
        let tracks = [
            makeTrack(title: "夜曲", artist: "周杰伦", album: "十一月的萧邦", fileName: "yequ.mp3", format: .mp3),
            makeTrack(title: "晴天", artist: "周杰伦", album: "叶惠美", fileName: "qingtian.mp3", format: .mp3),
        ]
        try await database.upsertTracks(tracks)

        let chinese = try await database.searchTracks(query: "夜曲")
        XCTAssertEqual(chinese.map { $0.title }, ["夜曲"])

        let byArtist = try await database.searchTracks(query: "周杰伦")
        XCTAssertEqual(byArtist.count, 2)

        let multiWord = try await database.searchTracks(query: "周杰伦 夜")
        XCTAssertEqual(multiWord.map { $0.title }, ["夜曲"])
    }

    func testSearchIgnoresPunctuationAndEmptyQueries() async throws {
        let database = try makeDatabase()
        try await database.upsertTrack(makeTrack())

        let quoted = try await database.searchTracks(query: "nocturne\"; --")
        XCTAssertEqual(quoted.count, 1)

        // Injection-style input must neither crash nor leak FTS5 syntax;
        // leftover tokens simply AND into an empty result.
        let injection = try await database.searchTracks(query: "nocturne\"; DROP TABLE tracks; --")
        XCTAssertTrue(injection.isEmpty)

        let empty = try await database.searchTracks(query: "  !!!  ")
        XCTAssertTrue(empty.isEmpty)

        let none = try await database.searchTracks(query: "zeppelin")
        XCTAssertTrue(none.isEmpty)

        let count = try await database.trackCount()
        XCTAssertEqual(count, 1)
    }

    func testSearchLimitIsApplied() async throws {
        let database = try makeDatabase()
        let tracks = (0..<30).map { makeTrack(title: "Echo \($0)", fileName: "echo\($0).mp3", format: .mp3) }
        try await database.upsertTracks(tracks)

        let limited = try await database.searchTracks(query: "echo", limit: 5)
        XCTAssertEqual(limited.count, 5)
    }

    func testRecordPlayUpdatesCountersAndHistory() async throws {
        let database = try makeDatabase()
        let track = makeTrack()
        try await database.upsertTrack(track)
        let playedAt = Date(timeIntervalSince1970: 1_750_000_000)

        try await database.recordPlay(trackID: track.id, playedAt: playedAt)
        try await database.recordPlay(trackID: track.id, playedAt: playedAt.addingTimeInterval(60))

        let fetchedOpt = try await database.fetchTrack(id: track.id)
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched.playCount, 2)
        let lastPlayed = try XCTUnwrap(fetched.lastPlayedAt)
        XCTAssertEqual(lastPlayed.timeIntervalSince1970, 1_750_000_060, accuracy: 1)

        let history = try await database.fetchPlayHistory(limit: 10)
        XCTAssertEqual(history.count, 2)
        XCTAssertEqual(history.first?.trackID, track.id)
        let firstPlayedAt = try XCTUnwrap(history.first?.playedAt)
        XCTAssertEqual(firstPlayedAt.timeIntervalSince1970, 1_750_000_060, accuracy: 1)
    }

    func testFavoriteAndResumePosition() async throws {
        let database = try makeDatabase()
        let track = makeTrack()
        try await database.upsertTrack(track)

        try await database.setFavorite(trackID: track.id, isFavorite: true)
        let fetchedOpt = try await database.fetchTrack(id: track.id)
        var fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertTrue(fetched.isFavorite)

        try await database.updateResumePosition(trackID: track.id, seconds: 88.5)
        let refreshedOpt = try await database.fetchTrack(id: track.id)
        fetched = try XCTUnwrap(refreshedOpt)
        XCTAssertEqual(fetched.resumePositionSeconds, 88.5)

        try await database.updateResumePosition(trackID: track.id, seconds: nil)
        let clearedOpt = try await database.fetchTrack(id: track.id)
        fetched = try XCTUnwrap(clearedOpt)
        XCTAssertNil(fetched.resumePositionSeconds)
    }

    func testFileBackedDatabasePersistsAcrossReopen() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }

        let writer = try LibraryDatabase(inMemory: false, databaseURL: url)
        let track = makeTrack(title: "Persisted")
        try await writer.upsertTrack(track)

        let reopened = try LibraryDatabase(inMemory: false, databaseURL: url)
        let fetchedOpt = try await reopened.fetchTrack(id: track.id)
        let fetched = try XCTUnwrap(fetchedOpt)
        XCTAssertEqual(fetched.title, "Persisted")
    }

    func testFetchAllOrdersByTitleCaseInsensitive() async throws {
        let database = try makeDatabase()
        try await database.upsertTracks([
            makeTrack(title: "banana", fileName: "b.mp3", format: .mp3),
            makeTrack(title: "Apple", fileName: "a.mp3", format: .mp3),
        ])

        let all = try await database.fetchAllTracks()
        XCTAssertEqual(all.map { $0.title }, ["Apple", "banana"])
    }
}
