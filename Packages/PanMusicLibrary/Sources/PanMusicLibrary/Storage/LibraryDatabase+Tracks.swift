import Foundation
import GRDB
import PanMusicCore

// MARK: - Track storage operations

extension LibraryDatabase {
    /// Inserts or updates a single track (FTS index updates via triggers).
    public func upsertTrack(_ track: Track) async throws {
        try await queue.write { database in
            try TrackRecord(model: track).upsert(database)
        }
    }

    /// Inserts or updates a batch of tracks in one transaction.
    public func upsertTracks(_ tracks: [Track]) async throws {
        try await queue.write { database in
            for track in tracks {
                try TrackRecord(model: track).upsert(database)
            }
        }
    }

    /// Fetches one track by identifier.
    public func fetchTrack(id: UUID) async throws -> Track? {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("id") == id.uuidString)
                .fetchOne(database)?
                .model
        }
    }

    /// Fetches every track ordered by case-insensitive title.
    public func fetchAllTracks() async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .order(Column("title").collating(.nocase), Column("id"))
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Fetches a bounded slice of tracks ordered by title for smooth large-library scrolling.
    public func fetchTracksPage(offset: Int, limit: Int) async throws -> [Track] {
        let safeOffset = max(0, offset)
        let safeLimit = max(0, limit)
        guard safeLimit > 0 else { return [] }
        return try await queue.read { database in
            try TrackRecord
                .order(Column("title").collating(.nocase), Column("id"))
                .limit(safeLimit, offset: safeOffset)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Returns total track count in O(1) / index-only scan.
    public func fetchTrackCount() async throws -> Int {
        try await queue.read { database in
            try TrackRecord.fetchCount(database)
        }
    }

    /// Deletes a track; playlist memberships and play history cascade.
    @discardableResult
    public func deleteTrack(id: UUID) async throws -> Bool {
        try await queue.write { database in
            try TrackRecord
                .filter(Column("id") == id.uuidString)
                .deleteAll(database) > 0
        }
    }

    /// Toggles the favorite flag.
    public func setFavorite(trackID: UUID, isFavorite: Bool) async throws {
        try await queue.write { database in
            try database.execute(
                sql: "UPDATE tracks SET isFavorite = ? WHERE id = ?",
                arguments: [isFavorite, trackID.uuidString])
        }
    }

    /// Increments the play counter, stamps `lastPlayedAt`, appends history.
    public func recordPlay(trackID: UUID, playedAt: Date) async throws {
        try await queue.write { database in
            try database.execute(
                sql: "UPDATE tracks SET playCount = playCount + 1, lastPlayedAt = ? WHERE id = ?",
                arguments: [playedAt.timeIntervalSince1970, trackID.uuidString])
            try PlayHistoryRecord(trackID: trackID, playedAt: playedAt).insert(database)
        }
    }

    /// Stores or clears the audiobook/podcast resume position (seconds).
    public func updateResumePosition(trackID: UUID, seconds: Double?) async throws {
        try await queue.write { database in
            try database.execute(
                sql: "UPDATE tracks SET resumePositionSeconds = ? WHERE id = ?",
                arguments: [seconds, trackID.uuidString])
        }
    }

    /// Full-text search over title/artist/album/genre with prefix matching,
    /// ranked by FTS5 `bm25`.
    public func searchTracks(query: String, limit: Int = 100) async throws -> [Track] {
        let ftsQuery = FTSQueryBuilder.query(from: query)
        guard !ftsQuery.isEmpty else { return [] }
        return try await queue.read { database in
            try SQLRequest<TrackRecord>(
                sql: """
                SELECT tracks.* FROM tracks
                JOIN tracks_fts ON tracks_fts.rowid = tracks.rowid
                WHERE tracks_fts MATCH ?
                ORDER BY bm25(tracks_fts)
                LIMIT ?
                """,
                arguments: [ftsQuery, limit]
            )
            .fetchAll(database)
            .map { $0.model }
        }
    }
}
