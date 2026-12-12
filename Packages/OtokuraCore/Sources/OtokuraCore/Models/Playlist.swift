import Foundation

/// A user or smart playlist.
public struct Playlist: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// `true` when the playlist content is derived from rules instead of manual ordering.
    public var isSmart: Bool
    /// JSON-encoded rule payload for smart playlists (T5.4); `nil` for manual playlists.
    public var smartRuleJSON: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        isSmart: Bool = false,
        smartRuleJSON: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isSmart = isSmart
        self.smartRuleJSON = smartRuleJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
