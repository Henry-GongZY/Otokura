import Foundation
import PanMusicCore

/// Supported track-to-track transition modes for `NativeAudioEngine` and `PlaybackCoordinator`.
public enum AudioTransitionMode: Equatable, Hashable, Sendable {
    /// Stops at the end of each track and loads the next track on demand.
    case off
    /// Pre-schedules the next track for zero-gap continuous playback.
    case gapless
    /// Overlaps outgoing and incoming tracks with a fade transition (1–10 seconds).
    case crossfade(durationSeconds: Double)

    /// Allowed crossfade duration range in seconds (1s – 10s).
    public static let crossfadeDurationRange: ClosedRange<Double> = 1.0...10.0

    /// Validates that any crossfade duration falls within `1.0...10.0` seconds.
    public func validate() throws {
        if case .crossfade(let duration) = self {
            guard duration.isFinite, Self.crossfadeDurationRange.contains(duration) else {
                throw AudioTransitionError.invalidCrossfadeDuration(
                    duration,
                    allowed: Self.crossfadeDurationRange
                )
            }
        }
    }

    /// Returns the configured crossfade duration, or `nil` when not crossfading.
    public var crossfadeDurationSeconds: Double? {
        if case .crossfade(let duration) = self {
            return duration
        }
        return nil
    }
}

/// Errors raised when configuring gapless or crossfade transitions.
public enum AudioTransitionError: Error, Hashable, Sendable {
    case invalidCrossfadeDuration(Double, allowed: ClosedRange<Double>)
}

/// Events emitted by a `GaplessCrossfadeEngineProtocol` when an automatic
/// gapless or crossfade transition promotes the staged next track to active.
public enum AudioTransitionEvent: Equatable, Sendable {
    case advancedToPreloaded(url: URL)
}

/// Fade envelope shape used during crossfade transitions.
public enum CrossfadeCurve: String, Codable, CaseIterable, Hashable, Sendable {
    /// Constant-power cosine/sine curve (`cos(t * pi/2)`, `sin(t * pi/2)`).
    case equalPower
    /// Linear ramp (`1 - t`, `t`).
    case linear

    /// Computes normalized `(outgoing, incoming)` gains in `0...1` for `progress` clamped to `0...1`.
    public static func gains(
        progress: Double,
        curve: CrossfadeCurve = .equalPower
    ) -> (outgoing: Float, incoming: Float) {
        let clamped = min(max(progress.isFinite ? progress : 0, 0), 1)
        switch curve {
        case .equalPower:
            let angle = clamped * (.pi / 2.0)
            return (outgoing: Float(cos(angle)), incoming: Float(sin(angle)))
        case .linear:
            return (outgoing: Float(1.0 - clamped), incoming: Float(clamped))
        }
    }
}

/// Extended audio engine contract adding pre-scheduled gapless playback and
/// configurable crossfade transitions on top of `AudioEngineProtocol`.
public protocol GaplessCrossfadeEngineProtocol: AudioEngineProtocol {
    /// Currently configured transition mode.
    var transitionMode: AudioTransitionMode { get async }
    /// Updates the transition mode (validating any crossfade duration in `1...10s`).
    func setTransitionMode(_ mode: AudioTransitionMode) async throws
    /// Pre-stages `url` as the upcoming track for gapless or crossfade handoff;
    /// pass `nil` to clear any previously staged track.
    func prepareNext(url: URL?) async throws
    /// Currently staged next track URL, if any.
    var preloadedNextURL: URL? { get async }
    /// Stream of automatic track promotion events for coordinator synchronization.
    func transitionEventStream() async -> AsyncStream<AudioTransitionEvent>
}
