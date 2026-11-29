import Foundation

/// Persistence contract implemented by `GRDBLibraryRepository` in
/// `PanMusicLibrary`. All operations are async to keep call sites UI-safe.
public protocol LibraryRepositoryProtocol: Sendable {
    // MARK: - Tracks

    /// Inserts or updates a single track row.
    func upsert(track: Track) async throws
    /// Inserts or updates a batch of tracks in one transaction.
    func upsertTracks(_ tracks: [Track]) async throws
    /// Fetches one track by identifier.
    func track(id: UUID) async throws -> Track?
    /// Fetches every track, ordered by title.
    func allTracks() async throws -> [Track]
    /// Full-text search over title/artist/album (FTS5 backed).
    func searchTracks(query: String) async throws -> [Track]
    /// Deletes a track (and its playlist memberships) by identifier.
    func deleteTrack(id: UUID) async throws
    /// Toggles the favorite flag.
    func setFavorite(trackID: UUID, isFavorite: Bool) async throws
    /// Increments the play counter, stamps `lastPlayedAt` and appends history.
    func recordPlay(trackID: UUID, playedAt: Date) async throws
    /// Stores or clears the audiobook/podcast resume position (seconds).
    func updateResumePosition(trackID: UUID, seconds: Double?) async throws
    /// Tracks of one album ordered by disc/track number.
    func tracks(inAlbum title: String, byArtist artist: String) async throws -> [Track]
    /// Tracks of one artist ordered by album then track number.
    func tracks(byArtist name: String) async throws -> [Track]
    /// Tracks sharing one genre.
    func tracks(inGenre name: String) async throws -> [Track]
    /// Most recently imported tracks.
    func recentlyAddedTracks(limit: Int) async throws -> [Track]
    /// Most recently played tracks.
    func recentlyPlayedTracks(limit: Int) async throws -> [Track]
    /// All tracks flagged as favorite.
    func favoriteTracks() async throws -> [Track]

    // MARK: - Aggregates

    /// Album aggregates ordered by artist then title.
    func albums() async throws -> [Album]
    /// Artist aggregates ordered by name.
    func artists() async throws -> [Artist]
    /// Distinct genre names, sorted.
    func genres() async throws -> [String]

    // MARK: - Playlists

    /// Creates a manual playlist and returns the stored row.
    func createPlaylist(name: String) async throws -> Playlist
    /// Creates a smart playlist with a JSON-encoded rule payload.
    func createSmartPlaylist(name: String, ruleJSON: String) async throws -> Playlist
    /// Fetches every playlist ordered by creation date.
    func playlists() async throws -> [Playlist]
    /// Updates name/rule fields of an existing playlist.
    func updatePlaylist(_ playlist: Playlist) async throws
    /// Deletes a playlist (tracks themselves are kept).
    func deletePlaylist(id: UUID) async throws
    /// Appends a track to the end of a playlist.
    func addTrack(trackID: UUID, toPlaylist playlistID: UUID) async throws
    /// Removes a track from a playlist.
    func removeTrack(trackID: UUID, fromPlaylist playlistID: UUID) async throws
    /// Persists a new track order for a playlist.
    func reorderPlaylistTracks(playlistID: UUID, orderedTrackIDs: [UUID]) async throws
    /// Tracks of a playlist in stored order.
    func playlistTracks(playlistID: UUID) async throws -> [Track]

    // MARK: - Play history

    /// Most recent play history entries.
    func playHistory(limit: Int) async throws -> [PlayHistoryEntry]

    // MARK: - Download tasks

    /// Inserts or updates a download task row.
    func upsert(downloadTask: DownloadTask) async throws
    /// Fetches every download task, newest first.
    func downloadTasks() async throws -> [DownloadTask]
    /// Fetches one download task by identifier.
    func downloadTask(id: UUID) async throws -> DownloadTask?
    /// Deletes a finished or cancelled download task row.
    func deleteDownloadTask(id: UUID) async throws

    // MARK: - Cloud accounts

    /// Inserts or updates a mounted cloud account.
    func upsert(cloudAccount: CloudAccount) async throws
    /// Fetches every mounted account, newest first.
    func cloudAccounts() async throws -> [CloudAccount]
    /// Deletes a mounted account (tracks are kept but unlinked).
    func deleteCloudAccount(id: UUID) async throws

    // MARK: - EQ presets

    /// Inserts or updates a user EQ preset.
    func upsert(eqPreset: EQPreset) async throws
    /// Built-in presets followed by user presets.
    func eqPresets() async throws -> [EQPreset]
    /// Deletes a user EQ preset; built-ins cannot be deleted.
    func deleteEQPreset(id: UUID) async throws
}
