import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class PlaylistStorageTests: XCTestCase {
    private func makeDatabase() throws -> LibraryDatabase {
        try LibraryDatabase(inMemory: true)
    }

    private func makeTrack(title: String, fileName: String) -> Track {
        Track(title: title, artist: "Artist", album: "Album", fileName: fileName)
    }

    func testCreateFetchAndUpdatePlaylist() async throws {
        let database = try makeDatabase()
        let created = try await database.createPlaylist(name: "Road Trip")

        let playlists = try await database.fetchPlaylists()
        XCTAssertEqual(playlists.count, 1)
        XCTAssertEqual(playlists.first?.name, "Road Trip")
        XCTAssertFalse(playlists.first?.isSmart ?? true)

        var updated = created
        updated.name = "Road Trip 2026"
        try await database.updatePlaylist(updated)

        let refreshed = try await database.fetchPlaylists()
        XCTAssertEqual(refreshed.first?.name, "Road Trip 2026")
        XCTAssertTrue(refreshed.first?.updatedAt.timeIntervalSince1970 ?? 0 >= updated.createdAt.timeIntervalSince1970)
    }

    func testSmartPlaylistRoundTrip() async throws {
        let database = try makeDatabase()
        _ = try await database.createSmartPlaylist(name: "Recently Added", ruleJSON: #"{"sort":"addedAt"}"#)

        let playlists = try await database.fetchPlaylists()
        XCTAssertTrue(playlists.first?.isSmart ?? false)
        XCTAssertEqual(playlists.first?.smartRuleJSON, #"{"sort":"addedAt"}"#)
    }

    func testAddFetchReorderAndRemoveTracks() async throws {
        let database = try makeDatabase()
        let playlist = try await database.createPlaylist(name: "Mix")
        let trackA = makeTrack(title: "A", fileName: "a.mp3")
        let trackB = makeTrack(title: "B", fileName: "b.mp3")
        let trackC = makeTrack(title: "C", fileName: "c.mp3")
        try await database.upsertTracks([trackA, trackB, trackC])

        try await database.addTrack(trackID: trackA.id, toPlaylist: playlist.id)
        try await database.addTrack(trackID: trackB.id, toPlaylist: playlist.id)
        try await database.addTrack(trackID: trackC.id, toPlaylist: playlist.id)

        var ordered = try await database.fetchPlaylistTracks(playlistID: playlist.id)
        XCTAssertEqual(ordered.map { $0.title }, ["A", "B", "C"])

        try await database.reorderPlaylistTracks(
            playlistID: playlist.id,
            orderedTrackIDs: [trackC.id, trackA.id, trackB.id])
        ordered = try await database.fetchPlaylistTracks(playlistID: playlist.id)
        XCTAssertEqual(ordered.map { $0.title }, ["C", "A", "B"])

        try await database.removeTrack(trackID: trackA.id, fromPlaylist: playlist.id)
        ordered = try await database.fetchPlaylistTracks(playlistID: playlist.id)
        XCTAssertEqual(ordered.map { $0.title }, ["C", "B"])
    }

    func testAddingSameTrackTwiceFails() async throws {
        let database = try makeDatabase()
        let playlist = try await database.createPlaylist(name: "Unique")
        let track = makeTrack(title: "A", fileName: "a.mp3")
        try await database.upsertTrack(track)
        try await database.addTrack(trackID: track.id, toPlaylist: playlist.id)

        do {
            try await database.addTrack(trackID: track.id, toPlaylist: playlist.id)
            XCTFail("Expected a primary key violation")
        } catch {
            // Composite primary key rejects duplicate membership.
        }
    }

    func testDeletePlaylistCascadesMembershipsButKeepsTracks() async throws {
        let database = try makeDatabase()
        let playlist = try await database.createPlaylist(name: "Gone")
        let track = makeTrack(title: "A", fileName: "a.mp3")
        try await database.upsertTrack(track)
        try await database.addTrack(trackID: track.id, toPlaylist: playlist.id)

        let deleted = try await database.deletePlaylist(id: playlist.id)
        XCTAssertTrue(deleted)

        let playlists = try await database.fetchPlaylists()
        XCTAssertTrue(playlists.isEmpty)
        let tracks = try await database.fetchAllTracks()
        XCTAssertEqual(tracks.count, 1)
    }

    func testDeleteTrackRemovesPlaylistMembership() async throws {
        let database = try makeDatabase()
        let playlist = try await database.createPlaylist(name: "Mix")
        let track = makeTrack(title: "A", fileName: "a.mp3")
        try await database.upsertTrack(track)
        try await database.addTrack(trackID: track.id, toPlaylist: playlist.id)

        _ = try await database.deleteTrack(id: track.id)

        let ordered = try await database.fetchPlaylistTracks(playlistID: playlist.id)
        XCTAssertTrue(ordered.isEmpty)
    }
}
