import Foundation
import PanMusicCore

/// SQLite-backed implementation of `LibraryRepositoryProtocol`.
///
/// Thin delegating facade over `LibraryDatabase`: the repository translates
/// protocol calls into queued database operations and keeps track/library
/// semantics (counters, cascade deletes, ordering) in one place.
public final class GRDBLibraryRepository: LibraryRepositoryProtocol, Sendable {
    /// The underlying storage engine; safe to share across concurrency domains.
    public let database: LibraryDatabase

    /// Creates a repository bound to `database`.
    public init(database: LibraryDatabase) {
        self.database = database
    }

    // MARK: - Tracks

    public func upsert(track: Track) async throws {
        try await database.upsertTrack(track)
    }

    public func upsertTracks(_ tracks: [Track]) async throws {
        try await database.upsertTracks(tracks)
    }

    public func track(id: UUID) async throws -> Track? {
        try await database.fetchTrack(id: id)
    }

    public func allTracks() async throws -> [Track] {
        try await database.fetchAllTracks()
    }

    /// Fetches a paged slice of tracks ordered by title for virtualized scroll rendering.
    public func tracksPage(offset: Int, limit: Int) async throws -> [Track] {
        try await database.fetchTracksPage(offset: offset, limit: limit)
    }

    /// Total number of tracks stored in the library.
    public func trackCount() async throws -> Int {
        try await database.fetchTrackCount()
    }

    public func searchTracks(query: String) async throws -> [Track] {
        try await database.searchTracks(query: query)
    }

    public func deleteTrack(id: UUID) async throws {
        _ = try await database.deleteTrack(id: id)
    }

    public func setFavorite(trackID: UUID, isFavorite: Bool) async throws {
        try await database.setFavorite(trackID: trackID, isFavorite: isFavorite)
    }

    public func recordPlay(trackID: UUID, playedAt: Date) async throws {
        try await database.recordPlay(trackID: trackID, playedAt: playedAt)
    }

    public func updateResumePosition(trackID: UUID, seconds: Double?) async throws {
        try await database.updateResumePosition(trackID: trackID, seconds: seconds)
    }

    public func tracks(inAlbum title: String, byArtist artist: String) async throws -> [Track] {
        try await database.fetchTracks(inAlbum: title, byArtist: artist)
    }

    public func tracks(byArtist name: String) async throws -> [Track] {
        try await database.fetchTracks(byArtist: name)
    }

    public func tracks(inGenre name: String) async throws -> [Track] {
        try await database.fetchTracks(inGenre: name)
    }

    public func recentlyAddedTracks(limit: Int) async throws -> [Track] {
        try await database.fetchRecentlyAddedTracks(limit: limit)
    }

    public func recentlyPlayedTracks(limit: Int) async throws -> [Track] {
        try await database.fetchRecentlyPlayedTracks(limit: limit)
    }

    public func favoriteTracks() async throws -> [Track] {
        try await database.fetchFavoriteTracks()
    }

    // MARK: - Aggregates

    public func albums() async throws -> [Album] {
        try await database.fetchAlbums()
    }

    public func artists() async throws -> [Artist] {
        try await database.fetchArtists()
    }

    public func genres() async throws -> [String] {
        try await database.fetchGenres()
    }

    // MARK: - Playlists

    public func createPlaylist(name: String) async throws -> Playlist {
        try await database.createPlaylist(name: name)
    }

    public func createSmartPlaylist(name: String, ruleJSON: String) async throws -> Playlist {
        try await database.createSmartPlaylist(name: name, ruleJSON: ruleJSON)
    }

    public func playlists() async throws -> [Playlist] {
        try await database.fetchPlaylists()
    }

    public func updatePlaylist(_ playlist: Playlist) async throws {
        try await database.updatePlaylist(playlist)
    }

    public func deletePlaylist(id: UUID) async throws {
        _ = try await database.deletePlaylist(id: id)
    }

    public func addTrack(trackID: UUID, toPlaylist playlistID: UUID) async throws {
        try await database.addTrack(trackID: trackID, toPlaylist: playlistID)
    }

    public func removeTrack(trackID: UUID, fromPlaylist playlistID: UUID) async throws {
        try await database.removeTrack(trackID: trackID, fromPlaylist: playlistID)
    }

    public func reorderPlaylistTracks(playlistID: UUID, orderedTrackIDs: [UUID]) async throws {
        try await database.reorderPlaylistTracks(playlistID: playlistID, orderedTrackIDs: orderedTrackIDs)
    }

    public func playlistTracks(playlistID: UUID) async throws -> [Track] {
        try await database.fetchPlaylistTracks(playlistID: playlistID)
    }

    // MARK: - Play history

    public func playHistory(limit: Int) async throws -> [PlayHistoryEntry] {
        try await database.fetchPlayHistory(limit: limit)
    }

    // MARK: - Download tasks

    public func upsert(downloadTask: DownloadTask) async throws {
        try await database.upsertDownloadTask(downloadTask)
    }

    public func downloadTasks() async throws -> [DownloadTask] {
        try await database.fetchDownloadTasks()
    }

    public func downloadTask(id: UUID) async throws -> DownloadTask? {
        try await database.fetchDownloadTask(id: id)
    }

    public func deleteDownloadTask(id: UUID) async throws {
        _ = try await database.deleteDownloadTask(id: id)
    }

    // MARK: - Cloud accounts

    public func upsert(cloudAccount: CloudAccount) async throws {
        try await database.upsertCloudAccount(cloudAccount)
    }

    public func cloudAccounts() async throws -> [CloudAccount] {
        try await database.fetchCloudAccounts()
    }

    public func deleteCloudAccount(id: UUID) async throws {
        _ = try await database.deleteCloudAccount(id: id)
    }

    // MARK: - EQ presets

    public func upsert(eqPreset: EQPreset) async throws {
        try await database.upsertEQPreset(eqPreset)
    }

    public func eqPresets() async throws -> [EQPreset] {
        try await database.fetchEQPresets()
    }

    public func deleteEQPreset(id: UUID) async throws {
        _ = try await database.deleteEQPreset(id: id)
    }
}
