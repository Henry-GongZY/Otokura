import Foundation
import PanMusicCore

/// In-memory `LibraryRepositoryProtocol` for cloud-layer tests.
final class MockLibraryRepository: LibraryRepositoryProtocol, @unchecked Sendable {
    private struct State {
        var tracksByID: [UUID: Track] = [:]
        var downloadTasksByID: [UUID: DownloadTask] = [:]
        var cloudAccountsByID: [UUID: CloudAccount] = [:]
    }

    private let lock = NSLock()
    private var state = State()

    // MARK: - Test helpers

    var allStoredTracks: [Track] {
        read { Array($0.tracksByID.values) }
    }

    var allStoredDownloadTasks: [DownloadTask] {
        read { Array($0.downloadTasksByID.values) }
    }

    func seedTrack(_ track: Track) {
        mutate { $0.tracksByID[track.id] = track }
    }

    // MARK: - Locking helpers (sync only, called from async protocol methods)

    private func read<T>(_ body: (State) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(state)
    }

    private func mutate(_ body: (inout State) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        body(&state)
    }

    // MARK: - Tracks

    func upsert(track: Track) async throws {
        mutate { $0.tracksByID[track.id] = track }
    }

    func upsertTracks(_ tracks: [Track]) async throws {
        mutate { state in
            for track in tracks {
                state.tracksByID[track.id] = track
            }
        }
    }

    func track(id: UUID) async throws -> Track? {
        read { $0.tracksByID[id] }
    }

    func allTracks() async throws -> [Track] {
        read { Array($0.tracksByID.values) }
    }

    func searchTracks(query: String) async throws -> [Track] { [] }

    func deleteTrack(id: UUID) async throws {
        mutate { $0.tracksByID.removeValue(forKey: id) }
    }

    func setFavorite(trackID: UUID, isFavorite: Bool) async throws {}

    func recordPlay(trackID: UUID, playedAt: Date) async throws {}

    func updateResumePosition(trackID: UUID, seconds: Double?) async throws {}

    func tracks(inAlbum title: String, byArtist artist: String) async throws -> [Track] { [] }

    func tracks(byArtist name: String) async throws -> [Track] { [] }

    func tracks(inGenre name: String) async throws -> [Track] { [] }

    func recentlyAddedTracks(limit: Int) async throws -> [Track] { [] }

    func recentlyPlayedTracks(limit: Int) async throws -> [Track] { [] }

    func favoriteTracks() async throws -> [Track] { [] }

    // MARK: - Aggregates

    func albums() async throws -> [Album] { [] }

    func artists() async throws -> [Artist] { [] }

    func genres() async throws -> [String] { [] }

    // MARK: - Playlists

    func createPlaylist(name: String) async throws -> Playlist {
        Playlist(name: name)
    }

    func createSmartPlaylist(name: String, ruleJSON: String) async throws -> Playlist {
        Playlist(name: name, isSmart: true, smartRuleJSON: ruleJSON)
    }

    func playlists() async throws -> [Playlist] { [] }

    func updatePlaylist(_ playlist: Playlist) async throws {}

    func deletePlaylist(id: UUID) async throws {}

    func addTrack(trackID: UUID, toPlaylist playlistID: UUID) async throws {}

    func removeTrack(trackID: UUID, fromPlaylist playlistID: UUID) async throws {}

    func reorderPlaylistTracks(playlistID: UUID, orderedTrackIDs: [UUID]) async throws {}

    func playlistTracks(playlistID: UUID) async throws -> [Track] { [] }

    // MARK: - Play history

    func playHistory(limit: Int) async throws -> [PlayHistoryEntry] { [] }

    // MARK: - Download tasks

    func upsert(downloadTask: DownloadTask) async throws {
        mutate { $0.downloadTasksByID[downloadTask.id] = downloadTask }
    }

    func downloadTasks() async throws -> [DownloadTask] {
        read { Array($0.downloadTasksByID.values) }
    }

    func downloadTask(id: UUID) async throws -> DownloadTask? {
        read { $0.downloadTasksByID[id] }
    }

    func deleteDownloadTask(id: UUID) async throws {
        mutate { $0.downloadTasksByID.removeValue(forKey: id) }
    }

    // MARK: - Cloud accounts

    func upsert(cloudAccount: CloudAccount) async throws {
        mutate { $0.cloudAccountsByID[cloudAccount.id] = cloudAccount }
    }

    func cloudAccounts() async throws -> [CloudAccount] {
        read { Array($0.cloudAccountsByID.values) }
    }

    func deleteCloudAccount(id: UUID) async throws {
        mutate { $0.cloudAccountsByID.removeValue(forKey: id) }
    }

    // MARK: - EQ presets

    func upsert(eqPreset: EQPreset) async throws {}

    func eqPresets() async throws -> [EQPreset] { [] }

    func deleteEQPreset(id: UUID) async throws {}
}
