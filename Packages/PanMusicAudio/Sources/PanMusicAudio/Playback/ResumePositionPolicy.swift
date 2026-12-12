import Foundation
import PanMusicCore

/// Policy governing automatic playback position persistence and resume for
/// long-form content such as audiobooks, podcasts, and DJ mixes.
public struct ResumePositionPolicy: Hashable, Sendable {
    /// Master switch to enable or disable automatic resume tracking.
    public var enabled: Bool
    /// Tracks with duration at or above this threshold (default 10 minutes)
    /// automatically remember their playback position.
    public var minimumTrackDurationSeconds: Double
    /// Case-insensitive genres that always remember position regardless of duration.
    public var eligibleGenres: Set<String>
    /// Positions earlier than this threshold (seconds) are not persisted.
    public var minimumSavePositionSeconds: Double
    /// Remaining seconds from the end within which playback counts as finished
    /// and clears any saved resume position.
    public var completionClearThresholdSeconds: Double
    /// Playback progress delta (seconds) between periodic checkpoints.
    public var periodicSaveIntervalSeconds: Double
    /// Optional small rewind (seconds) applied when resuming spoken-word playback.
    public var rewindOnResumeSeconds: Double

    /// Standard policy matching typical audiobook/podcast players (10 min threshold, 2s rewind).
    public static let `default` = ResumePositionPolicy()

    public init(
        enabled: Bool = true,
        minimumTrackDurationSeconds: Double = 600,
        eligibleGenres: Set<String> = [
            "podcast",
            "podcasts",
            "audiobook",
            "audiobooks",
            "spoken word",
            "播客",
            "有声书",
        ],
        minimumSavePositionSeconds: Double = 5,
        completionClearThresholdSeconds: Double = 5,
        periodicSaveIntervalSeconds: Double = 10,
        rewindOnResumeSeconds: Double = 2
    ) {
        self.enabled = enabled
        self.minimumTrackDurationSeconds = minimumTrackDurationSeconds
        self.eligibleGenres = Set(eligibleGenres.map { $0.lowercased() })
        self.minimumSavePositionSeconds = minimumSavePositionSeconds
        self.completionClearThresholdSeconds = completionClearThresholdSeconds
        self.periodicSaveIntervalSeconds = periodicSaveIntervalSeconds
        self.rewindOnResumeSeconds = rewindOnResumeSeconds
    }

    /// Returns `true` if `track` should automatically save and restore playback position.
    public func shouldTrackResume(for track: Track, durationSeconds: Double) -> Bool {
        guard enabled else { return false }
        if let saved = track.resumePositionSeconds, saved > 0 {
            return true
        }
        let effectiveDuration = durationSeconds > 0 ? durationSeconds : (track.durationSeconds ?? 0)
        if effectiveDuration >= minimumTrackDurationSeconds {
            return true
        }
        if let genre = track.genre?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !genre.isEmpty,
           eligibleGenres.contains(genre) {
            return true
        }
        return false
    }

    /// Computes the position to persist, or `nil` when near the beginning or end of the track.
    public func normalizedPositionToSave(currentSeconds: Double, durationSeconds: Double) -> Double? {
        guard currentSeconds.isFinite, currentSeconds >= minimumSavePositionSeconds else {
            return nil
        }
        if durationSeconds > 0 {
            let maxValid = durationSeconds - completionClearThresholdSeconds
            guard maxValid > minimumSavePositionSeconds, currentSeconds < maxValid else {
                return nil
            }
        }
        return currentSeconds
    }

    /// Computes the seek target when resuming from `storedSeconds`, applying `rewindOnResumeSeconds`.
    public func targetResumePosition(storedSeconds: Double, durationSeconds: Double) -> Double? {
        guard enabled, storedSeconds.isFinite, storedSeconds > 0 else { return nil }
        if durationSeconds > 0 {
            let maxValid = durationSeconds - completionClearThresholdSeconds
            guard maxValid > 0, storedSeconds < maxValid else { return nil }
        }
        let adjusted = max(0, storedSeconds - max(0, rewindOnResumeSeconds))
        return adjusted > 0 ? adjusted : nil
    }
}
