import Foundation
import GRDB
import PanMusicCore

// MARK: - Playlist storage operations

extension LibraryDatabase {
    /// Creates a manual playlist and returns the stored row.
    public func createPlaylist(name: String) async throws -> Playlist {
        try await insertPlaylist(Playlist(name: name))
    }

    /// Creates a smart playlist with a JSON-encoded rule payload.
    public func createSmartPlaylist(name: String, ruleJSON: String) async throws -> Playlist {
        try await insertPlaylist(Playlist(name: name, isSmart: true, smartRuleJSON: ruleJSON))
    }

    private func insertPlaylist(_ playlist: Playlist) async throws -> Playlist {
        try await queue.write { database in
            try PlaylistRecord(model: playlist).insert(database)
        }
        return playlist
    }

    /// Fetches every playlist ordered by creation date.
    public func fetchPlaylists() async throws -> [Playlist] {
        try await queue.read { database in
            try PlaylistRecord
                .order(Column("createdAt"), Column("id"))
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Updates name/rule fields and stamps `updatedAt`.
    public func updatePlaylist(_ playlist: Playlist) async throws {
        var updated = playlist
        updated.updatedAt = Date()
        let record = PlaylistRecord(model: updated)
        try await queue.write { database in
            try record.update(database)
        }
    }

    /// Deletes a playlist; memberships cascade, tracks themselves are kept.
    @discardableResult
    public func deletePlaylist(id: UUID) async throws -> Bool {
        try await queue.write { database in
            try PlaylistRecord
                .filter(Column("id") == id.uuidString)
                .deleteAll(database) > 0
        }
    }

    /// Appends a track at the end of a playlist.
    public func addTrack(trackID: UUID, toPlaylist playlistID: UUID) async throws {
        try await queue.write { database in
            let maxPosition = try Int.fetchOne(
                database,
                sql: "SELECT COALESCE(MAX(position), -1) FROM playlist_tracks WHERE playlistID = ?",
                arguments: [playlistID.uuidString]) ?? -1
            try PlaylistTrackRecord(
                playlistID: playlistID,
                trackID: trackID,
                position: maxPosition + 1)
                .insert(database)
        }
    }

    /// Removes a track from a playlist.
    public func removeTrack(trackID: UUID, fromPlaylist playlistID: UUID) async throws {
        try await queue.write { database in
            _ = try PlaylistTrackRecord
                .filter(Column("playlistID") == playlistID.uuidString
                        && Column("trackID") == trackID.uuidString)
                .deleteAll(database)
        }
    }

    /// Persists a new track order in one transaction.
    public func reorderPlaylistTracks(playlistID: UUID, orderedTrackIDs: [UUID]) async throws {
        try await queue.write { database in
            try database.execute(
                sql: "DELETE FROM playlist_tracks WHERE playlistID = ?",
                arguments: [playlistID.uuidString])
            for (position, trackID) in orderedTrackIDs.enumerated() {
                try PlaylistTrackRecord(
                    playlistID: playlistID,
                    trackID: trackID,
                    position: position)
                    .insert(database)
            }
        }
    }

    /// Tracks of a playlist: evaluates `smartRuleJSON` for smart playlists,
    /// or returns manual playlist tracks in stored order.
    public func fetchPlaylistTracks(playlistID: UUID) async throws -> [Track] {
        let playlist = try await queue.read { database in
            try PlaylistRecord
                .filter(Column("id") == playlistID.uuidString)
                .fetchOne(database)?
                .model
        }
        if let playlist, playlist.isSmart, let ruleJSON = playlist.smartRuleJSON {
            let rule = try SmartPlaylistRule.decode(from: ruleJSON)
            return try await fetchSmartPlaylistTracks(rule: rule)
        }
        return try await queue.read { database in
            try SQLRequest<TrackRecord>(
                sql: """
                SELECT tracks.* FROM playlist_tracks
                JOIN tracks ON tracks.id = playlist_tracks.trackID
                WHERE playlist_tracks.playlistID = ?
                ORDER BY playlist_tracks.position
                """,
                arguments: [playlistID.uuidString]
            )
            .fetchAll(database)
            .map { $0.model }
        }
    }
}
