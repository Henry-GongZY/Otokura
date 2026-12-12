import Foundation

/// An album aggregation computed by the library repository.
///
/// `id` is a deterministic composite key (`normalizedArtist|normalizedTitle`)
/// rather than a UUID, so aggregate rows stay stable across rescans.
public struct Album: Identifiable, Codable, Hashable, Sendable {
    /// Deterministic composite key of the album.
    public var id: String
    public var title: String
    public var artist: String
    public var year: Int?
    public var genre: String?
    /// Shared artwork hash of the first track that carries one.
    public var artworkHash: String?
    public var trackCount: Int
    public var totalDurationSeconds: Double

    public init(
        id: String,
        title: String,
        artist: String,
        year: Int? = nil,
        genre: String? = nil,
        artworkHash: String? = nil,
        trackCount: Int,
        totalDurationSeconds: Double
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.year = year
        self.genre = genre
        self.artworkHash = artworkHash
        self.trackCount = trackCount
        self.totalDurationSeconds = totalDurationSeconds
    }
}
