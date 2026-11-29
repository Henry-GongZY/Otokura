import Foundation

/// An artist aggregation computed by the library repository.
///
/// `id` is the normalized artist name so aggregate rows stay stable across rescans.
public struct Artist: Identifiable, Codable, Hashable, Sendable {
    /// Deterministic key derived from the artist name.
    public var id: String
    public var name: String
    public var albumCount: Int
    public var trackCount: Int

    public init(id: String, name: String, albumCount: Int, trackCount: Int) {
        self.id = id
        self.name = name
        self.albumCount = albumCount
        self.trackCount = trackCount
    }
}
