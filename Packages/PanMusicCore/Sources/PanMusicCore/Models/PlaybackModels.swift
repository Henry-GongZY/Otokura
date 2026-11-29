import Foundation

/// High-level playback lifecycle state reported by the audio engine.
public enum PlaybackStatus: Codable, Hashable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case stopped
    case finished
    case failed(reason: String)
}

/// Immutable point-in-time snapshot of engine state, used for UI and
/// Now Playing synchronization.
public struct PlaybackSnapshot: Codable, Hashable, Sendable {
    public var status: PlaybackStatus
    public var currentTimeSeconds: Double
    public var durationSeconds: Double
    /// Playback rate in [0.5, 2.0].
    public var rate: Float
    /// Master volume in [0, 1].
    public var volume: Float

    public init(
        status: PlaybackStatus = .idle,
        currentTimeSeconds: Double = 0,
        durationSeconds: Double = 0,
        rate: Float = 1.0,
        volume: Float = 1.0
    ) {
        self.status = status
        self.currentTimeSeconds = currentTimeSeconds
        self.durationSeconds = durationSeconds
        self.rate = rate
        self.volume = volume
    }
}

/// One entry of the playback queue wrapping a `Track`.
public struct PlayQueueItem: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var track: Track
    public var addedAt: Date

    public init(id: UUID = UUID(), track: Track, addedAt: Date = Date()) {
        self.id = id
        self.track = track
        self.addedAt = addedAt
    }
}

/// A row of the play history ledger.
public struct PlayHistoryEntry: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var trackID: UUID
    public var playedAt: Date

    public init(id: UUID = UUID(), trackID: UUID, playedAt: Date) {
        self.id = id
        self.trackID = trackID
        self.playedAt = playedAt
    }
}
