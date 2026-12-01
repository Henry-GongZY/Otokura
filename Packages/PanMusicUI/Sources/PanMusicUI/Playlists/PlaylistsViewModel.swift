import Foundation
import Observation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary

/// View model for playlist management (CRUD, membership, reordering).
@MainActor
@Observable
public final class PlaylistsViewModel {
    private let appModel: AppModel

    public private(set) var playlists: [Playlist] = []
    public private(set) var selectedPlaylist: Playlist?
    public private(set) var playlistTracks: [Track] = []
    public private(set) var libraryTracks: [Track] = []
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    public init(appModel: AppModel) {
        self.appModel = appModel
    }

    var repository: GRDBLibraryRepository { appModel.repository }
    var player: PlaybackCoordinator { appModel.player }

    // MARK: - Loading

    public func loadPlaylists() async {
        isLoading = true
        defer { isLoading = false }
        playlists = (try? await repository.playlists()) ?? []
        libraryTracks = (try? await repository.allTracks()) ?? []
        if let selected = selectedPlaylist,
           let refreshed = playlists.first(where: { $0.id == selected.id }) {
            selectedPlaylist = refreshed
            playlistTracks = (try? await repository.playlistTracks(playlistID: refreshed.id)) ?? []
        }
    }

    /// Selects a playlist and loads its tracks.
    public func select(_ playlist: Playlist) async {
        selectedPlaylist = playlist
        playlistTracks = (try? await repository.playlistTracks(playlistID: playlist.id)) ?? []
    }

    // MARK: - CRUD

    /// Creates a manual playlist; returns false when the name is blank.
    @discardableResult
    public func createPlaylist(named name: String) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            errorMessage = "歌单名称不能为空"
            return false
        }
        do {
            _ = try await repository.createPlaylist(name: trimmed)
            errorMessage = nil
            await loadPlaylists()
            return true
        } catch {
            errorMessage = "\(error)"
            return false
        }
    }

    /// Renames a playlist.
    public func rename(_ playlist: Playlist, to name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        var updated = playlist
        updated.name = trimmed
        try? await repository.updatePlaylist(updated)
        await loadPlaylists()
    }

    /// Deletes a playlist (tracks stay in the library).
    public func delete(_ playlist: Playlist) async {
        try? await repository.deletePlaylist(id: playlist.id)
        if selectedPlaylist?.id == playlist.id {
            selectedPlaylist = nil
            playlistTracks = []
        }
        await loadPlaylists()
    }

    // MARK: - Membership

    /// Appends a library track to the playlist.
    public func addTrack(_ track: Track, to playlist: Playlist) async {
        try? await repository.addTrack(trackID: track.id, toPlaylist: playlist.id)
        await select(playlist)
        await loadPlaylists()
    }

    /// Removes a track from the playlist.
    public func removeTrack(_ track: Track, from playlist: Playlist) async {
        try? await repository.removeTrack(trackID: track.id, fromPlaylist: playlist.id)
        await select(playlist)
    }

    /// Moves a track inside the playlist and persists the new order.
    public func moveTrack(fromOffsets offsets: IndexSet, toOffset target: Int) async {
        guard let playlist = selectedPlaylist else { return }
        var ids = playlistTracks.map { $0.id }
        ids.move(fromOffsets: offsets, toOffset: target)
        playlistTracks = ids.compactMap { id in playlistTracks.first { $0.id == id } }
        try? await repository.reorderPlaylistTracks(playlistID: playlist.id, orderedTrackIDs: ids)
    }

    /// Plays the whole playlist starting at `track`.
    public func play(_ track: Track) async {
        await player.setQueue(playlistTracks, startIndex: playlistTracks.firstIndex { $0.id == track.id } ?? 0)
    }
}
