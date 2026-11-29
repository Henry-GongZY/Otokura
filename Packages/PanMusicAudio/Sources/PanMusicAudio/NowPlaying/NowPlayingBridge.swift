import Foundation
import MediaPlayer
import PanMusicCore
import PanMusicLibrary

/// Kinds of remote commands wired into `MPRemoteCommandCenter`.
public enum RemoteCommandKind: String, CaseIterable, Hashable, Sendable {
    case play
    case pause
    case togglePlayPause
    case next
    case previous
    case skipForward
    case skipBackward
    case changePosition
}

/// Routes remote command kinds to async actions.
///
/// Keeping the mapping outside `MPRemoteCommandCenter` wiring makes the
/// command dispatch unit-testable on every platform.
@MainActor
public final class RemoteCommandRouter {
    /// Action per command kind; `changePosition` receives the target seconds.
    public var actions: [RemoteCommandKind: @Sendable (Double?) async -> Void] = [:]

    public init() {}

    /// Executes the registered action for `kind`, if any.
    public func perform(_ kind: RemoteCommandKind, position: Double? = nil) -> MPRemoteCommandHandlerStatus {
        guard let action = actions[kind] else { return .commandFailed }
        Task { await action(position) }
        return .success
    }
}

/// Bridges playback metadata, artwork and progress to the system Now Playing
/// experience (Lock Screen / Control Center / menu bar) and registers remote
/// commands (play/pause/next/previous/seek/skip ±15s).
@MainActor
public final class NowPlayingBridge {
    /// Router whose actions are wired by the playback coordinator.
    public let router = RemoteCommandRouter()

    private let infoCenter: MPNowPlayingInfoCenter
    private let commandCenter: MPRemoteCommandCenter

    private(set) var nowPlayingInfo: [String: Any] = [:]
    private(set) var commandsRegistered = false

    /// Creates the bridge; defaults to the system shared centers.
    public init(
        infoCenter: MPNowPlayingInfoCenter? = nil,
        commandCenter: MPRemoteCommandCenter? = nil
    ) {
        self.infoCenter = infoCenter ?? MPNowPlayingInfoCenter.default()
        self.commandCenter = commandCenter ?? MPRemoteCommandCenter.shared()
    }

    // MARK: - Now Playing info

    /// Replaces Now Playing metadata for `track` (nil clears the metadata).
    public func updateMetadata(track: Track?, artworkImage: ArtworkImage?) {
        var info: [String: Any] = [:]
        if let track {
            info[MPMediaItemPropertyTitle] = track.title
            if let artist = track.artist {
                info[MPMediaItemPropertyArtist] = artist
            }
            if let album = track.album {
                info[MPMediaItemPropertyAlbumTitle] = album
            }
            if let genre = track.genre {
                info[MPMediaItemPropertyGenre] = genre
            }
            if let duration = track.durationSeconds {
                info[MPMediaItemPropertyPlaybackDuration] = duration
            }
            info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.audio.rawValue
        }
        if let artworkImage {
            info[MPMediaItemPropertyArtwork] = makeArtwork(artworkImage)
        }
        nowPlayingInfo = info
        infoCenter.nowPlayingInfo = info
    }

    /// Publishes the latest progress snapshot (elapsed time, duration, rate).
    public func updateProgress(_ snapshot: PlaybackSnapshot) {
        nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] = snapshot.durationSeconds
        nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] = snapshot.currentTimeSeconds
        let publishedRate: Float = snapshot.status == .playing ? snapshot.rate : 0.0
        nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] = publishedRate
        infoCenter.nowPlayingInfo = nowPlayingInfo
    }

    /// Clears all Now Playing information (e.g. after stopping playback).
    public func clear() {
        nowPlayingInfo = [:]
        infoCenter.nowPlayingInfo = nil
    }

    // MARK: - Remote commands

    /// Registers play/pause/toggle, next/previous, skip ±15s and position
    /// commands on the shared `MPRemoteCommandCenter`.
    public func registerCommands() {
        guard !commandsRegistered else { return }
        commandsRegistered = true
        let router = router

        commandCenter.playCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.play) }
            return .success
        }
        commandCenter.pauseCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.pause) }
            return .success
        }
        commandCenter.togglePlayPauseCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.togglePlayPause) }
            return .success
        }
        commandCenter.nextTrackCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.next) }
            return .success
        }
        commandCenter.previousTrackCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.previous) }
            return .success
        }
        commandCenter.skipForwardCommand.preferredIntervals = [15]
        commandCenter.skipForwardCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.skipForward) }
            return .success
        }
        commandCenter.skipBackwardCommand.preferredIntervals = [15]
        commandCenter.skipBackwardCommand.addTarget { _ in
            Task { @MainActor in _ = router.perform(.skipBackward) }
            return .success
        }
        commandCenter.changePlaybackPositionCommand.addTarget { event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in _ = router.perform(.changePosition, position: positionEvent.positionTime) }
            return .success
        }
    }

    /// Removes every registered command target.
    public func unregisterCommands() {
        guard commandsRegistered else { return }
        commandsRegistered = false
        commandCenter.playCommand.removeTarget(nil)
        commandCenter.pauseCommand.removeTarget(nil)
        commandCenter.togglePlayPauseCommand.removeTarget(nil)
        commandCenter.nextTrackCommand.removeTarget(nil)
        commandCenter.previousTrackCommand.removeTarget(nil)
        commandCenter.skipForwardCommand.removeTarget(nil)
        commandCenter.skipBackwardCommand.removeTarget(nil)
        commandCenter.changePlaybackPositionCommand.removeTarget(nil)
    }

    // MARK: - Diagnostics

    /// Preferred skip-forward intervals (diagnostics/tests).
    var commandCenterSkipIntervalsForward: [NSNumber]? {
        commandCenter.skipForwardCommand.preferredIntervals as? [NSNumber]
    }

    /// Preferred skip-backward intervals (diagnostics/tests).
    var commandCenterSkipIntervalsBackward: [NSNumber]? {
        commandCenter.skipBackwardCommand.preferredIntervals as? [NSNumber]
    }

    // MARK: - Artwork

    private func makeArtwork(_ image: ArtworkImage) -> MPMediaItemArtwork {
        let size = image.size
        return MPMediaItemArtwork(boundsSize: size) { _ in image }
    }
}
