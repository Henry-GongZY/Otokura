import Foundation
import PanMusicCore

/// Repeat behavior applied when a track finishes.
public enum RepeatMode: String, Codable, CaseIterable, Hashable, Sendable {
    /// Stop at the end of the queue.
    case off
    /// Wrap around to the first track.
    case all
    /// Replay the current track forever.
    case one
}
