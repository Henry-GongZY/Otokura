import Foundation
import PanMusicCore

// MARK: - Audiobook / Podcast position resume

extension PlaybackCoordinator {
    /// Manually bookmarks the current playback position for the active track
    /// (works even for short music tracks outside automatic duration/genre rules).
    public func saveCurrentResumePosition() async {
        guard let current = currentIndexValue, queueItems.indices.contains(current) else { return }
        let track = queueItems[current].track
        let position = await engine.currentTimeSeconds
        let duration = await effectiveDuration(for: track)
        let toSave = resumePolicy.normalizedPositionToSave(
            currentSeconds: position,
            durationSeconds: duration
        )
        await persistResume(seconds: toSave, forTrackID: track.id, queueIndex: current)
    }

    /// Clears any saved resume position for `trackID`.
    public func clearResumePosition(for trackID: UUID) async {
        let index = queueItems.firstIndex { $0.track.id == trackID }
        await persistResume(seconds: nil, forTrackID: trackID, queueIndex: index)
    }

    /// Saves the active track's position if it satisfies `resumePolicy`.
    func persistResumePositionForCurrentTrack() async {
        guard let current = currentIndexValue, queueItems.indices.contains(current) else { return }
        let track = queueItems[current].track
        let duration = await effectiveDuration(for: track)
        guard resumePolicy.shouldTrackResume(for: track, durationSeconds: duration) else { return }
        let position = await engine.currentTimeSeconds
        let toSave = resumePolicy.normalizedPositionToSave(
            currentSeconds: position,
            durationSeconds: duration
        )
        await persistResume(seconds: toSave, forTrackID: track.id, queueIndex: current)
    }

    /// Restores the saved resume position (if any) on the freshly loaded track before `engine.play()`.
    func applyResumePositionIfNeeded(for track: Track, queueIndex: Int) async {
        let latestTrack = (try? await repository.track(id: track.id)) ?? track
        if queueItems.indices.contains(queueIndex), queueItems[queueIndex].track.id == latestTrack.id {
            queueItems[queueIndex].track.resumePositionSeconds = latestTrack.resumePositionSeconds
        }
        let duration = await effectiveDuration(for: latestTrack)
        guard resumePolicy.shouldTrackResume(for: latestTrack, durationSeconds: duration),
              let stored = latestTrack.resumePositionSeconds,
              let target = resumePolicy.targetResumePosition(
                  storedSeconds: stored,
                  durationSeconds: duration
              ) else {
            lastResumeCheckpointSeconds = 0
            return
        }
        try? await engine.seek(to: target)
        lastResumeCheckpointSeconds = target
    }

    /// Periodically checkpoints progress during long-form playback.
    func maybeCheckpointResumePosition(for snapshot: PlaybackSnapshot) {
        guard playing,
              let current = currentIndexValue,
              queueItems.indices.contains(current) else {
            return
        }
        let track = queueItems[current].track
        let duration = snapshot.durationSeconds > 0 ? snapshot.durationSeconds : (track.durationSeconds ?? 0)
        guard resumePolicy.shouldTrackResume(for: track, durationSeconds: duration) else { return }

        let delta = abs(snapshot.currentTimeSeconds - lastResumeCheckpointSeconds)
        guard delta >= resumePolicy.periodicSaveIntervalSeconds else { return }
        lastResumeCheckpointSeconds = snapshot.currentTimeSeconds

        let normalized = resumePolicy.normalizedPositionToSave(
            currentSeconds: snapshot.currentTimeSeconds,
            durationSeconds: duration
        )
        let trackID = track.id
        if queueItems.indices.contains(current) {
            queueItems[current].track.resumePositionSeconds = normalized
        }
        let repo = repository
        Task {
            try? await repo.updateResumePosition(trackID: trackID, seconds: normalized)
        }
    }

    /// Clears the saved resume position when a track completes naturally.
    func clearResumePositionOnFinish() async {
        guard let current = currentIndexValue, queueItems.indices.contains(current) else { return }
        let track = queueItems[current].track
        let duration = await effectiveDuration(for: track)
        guard resumePolicy.shouldTrackResume(for: track, durationSeconds: duration) else { return }
        await persistResume(seconds: nil, forTrackID: track.id, queueIndex: current)
    }

    /// Updates persisted resume position immediately after an explicit `seek(to:)`.
    func persistResumeAfterSeek(to seconds: Double) async {
        guard let current = currentIndexValue, queueItems.indices.contains(current) else { return }
        let track = queueItems[current].track
        let duration = await effectiveDuration(for: track)
        guard resumePolicy.shouldTrackResume(for: track, durationSeconds: duration) else { return }
        let normalized = resumePolicy.normalizedPositionToSave(
            currentSeconds: seconds,
            durationSeconds: duration
        )
        await persistResume(seconds: normalized, forTrackID: track.id, queueIndex: current)
    }

    // MARK: - Helpers

    private func effectiveDuration(for track: Track) async -> Double {
        let engineDuration = await engine.durationSeconds
        return engineDuration > 0 ? engineDuration : (track.durationSeconds ?? 0)
    }

    private func persistResume(seconds: Double?, forTrackID trackID: UUID, queueIndex: Int?) async {
        lastResumeCheckpointSeconds = seconds ?? 0
        if let queueIndex, queueItems.indices.contains(queueIndex), queueItems[queueIndex].track.id == trackID {
            queueItems[queueIndex].track.resumePositionSeconds = seconds
        }
        try? await repository.updateResumePosition(trackID: trackID, seconds: seconds)
    }
}
