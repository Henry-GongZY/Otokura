import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud
@testable import PanMusicUI

@MainActor
final class PlaylistsViewModelTests: XCTestCase {
    private var appModel: AppModel!
    private var viewModel: PlaylistsViewModel!

    override func setUp() async throws {
        appModel = try AppModelFactory.makeInMemory()
        viewModel = PlaylistsViewModel(appModel: appModel)
    }

    private func seedTracks() async throws {
        let tracks = [
            Track(title: "A", fileName: "a.mp3", filePath: "/local/a.mp3"),
            Track(title: "B", fileName: "b.mp3", filePath: "/local/b.mp3"),
            Track(title: "C", fileName: "c.mp3", filePath: "/local/c.mp3"),
        ]
        try await appModel.repository.upsertTracks(tracks)
        await viewModel.loadPlaylists()
    }

    func testCreateRejectsBlankNames() async {
        let created = await viewModel.createPlaylist(named: "   ")
        XCTAssertFalse(created)
        XCTAssertNotNil(viewModel.errorMessage)
    }

    func testCreateAndListPlaylists() async {
        _ = await viewModel.createPlaylist(named: "Road Trip")
        _ = await viewModel.createPlaylist(named: "Focus")
        await viewModel.loadPlaylists()

        XCTAssertEqual(viewModel.playlists.map { $0.name }, ["Road Trip", "Focus"])
    }

    func testAddRemoveAndReorderTracks() async throws {
        try await seedTracks()
        _ = await viewModel.createPlaylist(named: "Mix")
        let playlist = try XCTUnwrap(viewModel.playlists.first)
        await viewModel.select(playlist)

        for title in ["A", "B", "C"] {
            let track = try XCTUnwrap(viewModel.libraryTracks.first { $0.title == title })
            await viewModel.addTrack(track, to: playlist)
        }
        XCTAssertEqual(viewModel.playlistTracks.map { $0.title }, ["A", "B", "C"])

        // Move the last item to the front.
        await viewModel.moveTrack(fromOffsets: IndexSet(integer: 2), toOffset: 0)
        XCTAssertEqual(viewModel.playlistTracks.map { $0.title }, ["C", "A", "B"])

        let persisted = try await appModel.repository.playlistTracks(playlistID: playlist.id)
        XCTAssertEqual(persisted.map { $0.title }, ["C", "A", "B"], "Order persists across reloads")

        let removed = try XCTUnwrap(viewModel.playlistTracks.first { $0.title == "A" })
        await viewModel.removeTrack(removed, from: playlist)
        XCTAssertEqual(viewModel.playlistTracks.map { $0.title }, ["C", "B"])
    }

    func testRenameAndDelete() async throws {
        _ = await viewModel.createPlaylist(named: "Old")
        let playlist = try XCTUnwrap(viewModel.playlists.first)

        await viewModel.rename(playlist, to: "New")
        XCTAssertEqual(viewModel.playlists.map { $0.name }, ["New"])

        await viewModel.delete(playlist)
        XCTAssertTrue(viewModel.playlists.isEmpty)
    }

    func testPlayStartsPlaylistQueue() async throws {
        try await seedTracks()
        _ = await viewModel.createPlaylist(named: "Mix")
        let playlist = try XCTUnwrap(viewModel.playlists.first)
        await viewModel.select(playlist)
        for title in ["A", "B"] {
            let track = try XCTUnwrap(viewModel.libraryTracks.first { $0.title == title })
            await viewModel.addTrack(track, to: playlist)
        }

        let first = try XCTUnwrap(viewModel.playlistTracks.first)
        await viewModel.play(first)

        XCTAssertEqual(appModel.player.queue.count, 2)
        XCTAssertEqual(appModel.player.currentTrack?.title, "A")
    }
}
