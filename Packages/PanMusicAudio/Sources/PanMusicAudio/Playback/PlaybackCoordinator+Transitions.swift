import Foundation
import PanMusicCore

// MARK: - Gapless & Crossfade coordination

extension PlaybackCoordinator {
    /// Updates the gapless / crossfade transition mode on both the coordinator and engine.
    public func setTransitionMode(_ mode: AudioTransitionMode) async throws {
        try mode.validate()
        transitionModeValue = mode
        if let gaplessEngine = engine as? any GaplessCrossfadeEngineProtocol {
            try await gaplessEngine.setTransitionMode(mode)
        }
        await refreshPreloadedNextTrack()
    }

    /// Starts observing automatic track-promotion events from a `GaplessCrossfadeEngineProtocol`.
    func startTransitionObservationIfSupported() {
        guard let gaplessEngine = engine as? any GaplessCrossfadeEngineProtocol else {
            markTransitionObservationReady()
            return
        }
        transitionObservationTask = Task { [weak self] in
            let stream = await gaplessEngine.transitionEventStream()
            self?.markTransitionObservationReady()
            for await event in stream {
                guard let self else { break }
                await self.handleTransitionEvent(event)
            }
        }
    }

    func handleTransitionEvent(_ event: AudioTransitionEvent) async {
        switch event {
        case .advancedToPreloaded(let url):
            await clearResumePositionOnFinish()
            guard let nextIndex = nextIndexForTransition() else { return }
            currentIndexValue = nextIndex
            let nextTrack = queueItems[nextIndex].track
            lastResumeCheckpointSeconds = 0
            playing = true
            recordPlay(for: nextTrack)
            await publishNowPlayingMetadata(for: nextTrack)
            if let gaplessEngine = engine as? any GaplessCrossfadeEngineProtocol {
                let snapshot = await gaplessEngine.currentSnapshot()
                snapshotValue = snapshot
            }
            _ = url
            await refreshPreloadedNextTrack()
        }
    }

    /// Pre-stages the upcoming track in `GaplessCrossfadeEngineProtocol` when eligible.
    func refreshPreloadedNextTrack() async {
        guard let gaplessEngine = engine as? any GaplessCrossfadeEngineProtocol else { return }
        guard transitionModeValue != .off,
              playing,
              let nextIndex = nextIndexForTransition() else {
            try? await gaplessEngine.prepareNext(url: nil)
            return
        }
        let nextTrack = queueItems[nextIndex].track
        // Tracks with a pending audiobook/podcast resume offset must seek on load instead of starting at frame 0.
        if let storedResume = nextTrack.resumePositionSeconds, storedResume > 0 {
            try? await gaplessEngine.prepareNext(url: nil)
            return
        }
        let url = await trackURLResolver(nextTrack)
        try? await gaplessEngine.prepareNext(url: url)
    }

    func nextIndexForTransition() -> Int? {
        guard !queueItems.isEmpty, let current = currentIndexValue else { return nil }
        switch repeatModeValue {
        case .one:
            return nil
        case .all:
            return queueItems.count > 1 ? (current + 1) % queueItems.count : nil
        case .off:
            return current + 1 < queueItems.count ? current + 1 : nil
        }
    }
}
