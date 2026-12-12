import Foundation

/// Shared constants for the PanMusic app and WidgetKit extension.
public enum PanMusicWidgetConstants {
    /// App Group identifier shared between the main app and widget extension.
    public static let appGroupIdentifier = "group.com.panmusic.ios"
    /// WidgetKit kind identifier for the Now Playing widget.
    public static let nowPlayingWidgetKind = "com.panmusic.ios.widget.nowplaying"
}

/// Lightweight, App-Group-serializable snapshot rendered by the WidgetKit Now Playing widget.
public struct WidgetPlaybackState: Codable, Hashable, Sendable {
    public var trackID: UUID?
    public var title: String
    public var artist: String
    public var album: String?
    public var isPlaying: Bool
    public var elapsedSeconds: Double
    public var durationSeconds: Double
    public var formatLabel: String?
    public var artworkJPEGData: Data?
    public var updatedAt: Date

    public init(
        trackID: UUID? = nil,
        title: String = "未在播放",
        artist: String = "PanMusic",
        album: String? = nil,
        isPlaying: Bool = false,
        elapsedSeconds: Double = 0,
        durationSeconds: Double = 0,
        formatLabel: String? = nil,
        artworkJPEGData: Data? = nil,
        updatedAt: Date = Date()
    ) {
        self.trackID = trackID
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.elapsedSeconds = elapsedSeconds
        self.durationSeconds = durationSeconds
        self.formatLabel = formatLabel
        self.artworkJPEGData = artworkJPEGData
        self.updatedAt = updatedAt
    }

    /// Normalized playback progress in `0...1`.
    public var progress: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(max(elapsedSeconds / durationSeconds, 0), 1)
    }

    /// Placeholder snapshot shown in WidgetKit previews and uninitialized galleries.
    public static let placeholder = WidgetPlaybackState(
        title: "夜曲",
        artist: "PanMusic Hi-Res",
        album: "十一月的萧邦",
        isPlaying: true,
        elapsedSeconds: 82,
        durationSeconds: 226,
        formatLabel: "FLAC 24-bit"
    )
}

/// Playback actions triggered from Siri AppIntents or interactive WidgetKit buttons.
public enum WidgetPlaybackCommand: Codable, Hashable, Sendable {
    case play
    case pause
    case togglePlayPause
    case nextTrack
    case previousTrack
    case playFavorites
    case shuffleLibrary
    case setSleepTimer(minutes: Int)
    case playTrack(id: UUID)
}

/// Persists `WidgetPlaybackState` and pending widget commands via an App Group
/// `UserDefaults` suite (with safe fallback to `.standard` in test/simulator sandboxes).
public final class WidgetPlaybackStore: @unchecked Sendable {
    public static let shared = WidgetPlaybackStore()

    private enum Keys {
        static let playbackState = "panmusic.widget.playback_state"
        static let pendingCommands = "panmusic.widget.pending_commands"
    }

    private let defaults: UserDefaults
    private let lock = NSLock()

    public init(suiteName: String = PanMusicWidgetConstants.appGroupIdentifier) {
        self.defaults = UserDefaults(suiteName: suiteName) ?? .standard
    }

    public init(userDefaults: UserDefaults) {
        self.defaults = userDefaults
    }

    /// Saves the latest Now Playing snapshot for WidgetKit consumption.
    public func saveState(_ state: WidgetPlaybackState) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        lock.withLock {
            defaults.set(data, forKey: Keys.playbackState)
        }
    }

    /// Loads the last saved Now Playing snapshot, or a default idle snapshot when none exists.
    public func loadState() -> WidgetPlaybackState {
        let data = lock.withLock {
            defaults.data(forKey: Keys.playbackState)
        }
        guard let data, let decoded = try? JSONDecoder().decode(WidgetPlaybackState.self, from: data) else {
            return WidgetPlaybackState()
        }
        return decoded
    }

    /// Queues a command when the main app handler is not yet active (e.g. cold Widget launch).
    public func enqueueCommand(_ command: WidgetPlaybackCommand) {
        lock.withLock {
            var queue = readQueueLocked()
            queue.append(command)
            writeQueueLocked(queue)
        }
    }

    /// Reads and clears all queued commands atomically.
    public func consumePendingCommands() -> [WidgetPlaybackCommand] {
        lock.withLock {
            let queue = readQueueLocked()
            if !queue.isEmpty {
                defaults.removeObject(forKey: Keys.pendingCommands)
            }
            return queue
        }
    }

    /// Clears persisted state and pending commands.
    public func clear() {
        lock.withLock {
            defaults.removeObject(forKey: Keys.playbackState)
            defaults.removeObject(forKey: Keys.pendingCommands)
        }
    }

    private func readQueueLocked() -> [WidgetPlaybackCommand] {
        guard let data = defaults.data(forKey: Keys.pendingCommands),
              let decoded = try? JSONDecoder().decode([WidgetPlaybackCommand].self, from: data) else {
            return []
        }
        return decoded
    }

    private func writeQueueLocked(_ queue: [WidgetPlaybackCommand]) {
        guard let data = try? JSONEncoder().encode(queue) else { return }
        defaults.set(data, forKey: Keys.pendingCommands)
    }
}
