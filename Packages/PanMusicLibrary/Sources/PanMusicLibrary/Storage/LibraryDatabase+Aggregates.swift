import Foundation
import GRDB
import PanMusicCore

/// Decoded row of the album aggregation query.
private struct AlbumRow: Decodable, FetchableRecord {
    let albumTitle: String
    let albumArtist: String
    let trackCount: Int
    let totalDuration: Double
    let year: Int?
    let genre: String?
    let artworkHash: String?
}

/// Decoded row of the artist aggregation query.
private struct ArtistRow: Decodable, FetchableRecord {
    let name: String
    let albumCount: Int
    let trackCount: Int
}

// MARK: - Aggregation queries (albums / artists / genres / curated lists)

extension LibraryDatabase {
    /// Album aggregates ordered by artist then title.
    public func fetchAlbums() async throws -> [Album] {
        try await queue.read { database in
            try SQLRequest<AlbumRow>(
                sql: """
                SELECT
                  COALESCE(album, '') AS albumTitle,
                  COALESCE(artist, '') AS albumArtist,
                  COUNT(*) AS trackCount,
                  COALESCE(SUM(durationSeconds), 0) AS totalDuration,
                  MAX(year) AS year,
                  (SELECT genre FROM tracks g
                   WHERE g.album = tracks.album
                     AND COALESCE(g.artist, '') = COALESCE(tracks.artist, '')
                     AND g.genre IS NOT NULL LIMIT 1) AS genre,
                  (SELECT artworkHash FROM tracks h
                   WHERE h.album = tracks.album
                     AND COALESCE(h.artist, '') = COALESCE(tracks.artist, '')
                     AND h.artworkHash IS NOT NULL LIMIT 1) AS artworkHash
                FROM tracks
                WHERE album IS NOT NULL AND artist IS NOT NULL
                GROUP BY album, artist
                ORDER BY artist COLLATE NOCASE, album COLLATE NOCASE
                """
            )
            .fetchAll(database)
            .map { row in
                Album(
                    id: Self.albumID(artist: row.albumArtist, title: row.albumTitle),
                    title: row.albumTitle,
                    artist: row.albumArtist,
                    year: row.year,
                    genre: row.genre,
                    artworkHash: row.artworkHash,
                    trackCount: row.trackCount,
                    totalDurationSeconds: row.totalDuration)
            }
        }
    }

    /// Deterministic album composite key.
    public static func albumID(artist: String, title: String) -> String {
        "\(artist.lowercased())|\(title.lowercased())"
    }

    /// Artist aggregates ordered by name.
    public func fetchArtists() async throws -> [Artist] {
        try await queue.read { database in
            try SQLRequest<ArtistRow>(
                sql: """
                SELECT
                  COALESCE(artist, '') AS name,
                  COUNT(DISTINCT album) AS albumCount,
                  COUNT(*) AS trackCount
                FROM tracks
                WHERE artist IS NOT NULL
                GROUP BY artist
                ORDER BY name COLLATE NOCASE
                """
            )
            .fetchAll(database)
            .map { row in
                Artist(
                    id: row.name.lowercased(),
                    name: row.name,
                    albumCount: row.albumCount,
                    trackCount: row.trackCount)
            }
        }
    }

    /// Distinct genre names, sorted case-insensitively.
    public func fetchGenres() async throws -> [String] {
        try await queue.read { database in
            try String.fetchAll(
                database,
                sql: "SELECT DISTINCT genre FROM tracks WHERE genre IS NOT NULL ORDER BY genre COLLATE NOCASE")
        }
    }

    /// Tracks of one album ordered by disc/track number then title.
    public func fetchTracks(inAlbum title: String, byArtist artist: String) async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("album") == title && Column("artist") == artist)
                .order(sql: "discNumber, trackNumber, title COLLATE NOCASE, id")
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Tracks of one artist ordered by album then track number.
    public func fetchTracks(byArtist name: String) async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("artist") == name)
                .order(sql: "album COLLATE NOCASE, discNumber, trackNumber, title COLLATE NOCASE, id")
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Tracks sharing one genre, ordered by title.
    public func fetchTracks(inGenre name: String) async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("genre") == name)
                .order(sql: "title COLLATE NOCASE, id")
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Most recently imported tracks.
    public func fetchRecentlyAddedTracks(limit: Int) async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .order(sql: "addedAt DESC, id DESC")
                .limit(limit)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// Most recently played tracks; never-played tracks are excluded.
    public func fetchRecentlyPlayedTracks(limit: Int) async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("lastPlayedAt") != nil)
                .order(sql: "lastPlayedAt DESC, id DESC")
                .limit(limit)
                .fetchAll(database)
                .map { $0.model }
        }
    }

    /// All tracks flagged as favorite, ordered by title.
    public func fetchFavoriteTracks() async throws -> [Track] {
        try await queue.read { database in
            try TrackRecord
                .filter(Column("isFavorite") == true)
                .order(sql: "title COLLATE NOCASE, id")
                .fetchAll(database)
                .map { $0.model }
        }
    }
}
