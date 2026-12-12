import AVFAudio
import Foundation
import PanMusicCore

// MARK: - Gapless pre-scheduling & transition lifecycle

extension NativeAudioEngine {
    public var transitionMode: AudioTransitionMode {
        transitionModeValue
    }

    public var preloadedNextURL: URL? {
        stagedNext?.url
    }

    public func setTransitionMode(_ mode: AudioTransitionMode) async throws {
        try mode.validate()
        let previous = transitionModeValue
        transitionModeValue = mode
        if mode == .off {
            stagedNext = nil
            cancelCrossfade(restoreActiveVolume: true)
            return
        }
        if previous != mode, let staged = stagedNext {
            try? await prepareNext(url: staged.url)
        }
    }

    public func transitionEventStream() async -> AsyncStream<AudioTransitionEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioTransitionEvent.self)
        transitionContinuation = continuation
        return stream
    }

    public func prepareNext(url: URL?) async throws {
        guard let url else {
            stagedNext = nil
            return
        }
        guard transitionModeValue != .off else {
            stagedNext = nil
            return
        }

        let nextSource = try openSource(for: url)
        let format = nextSource.processingFormat
        let duration = nextSource.durationSeconds
        guard format.sampleRate > 0, duration > 0 else {
            throw AudioEngineError.loadFailed(description: "Empty or invalid next audio file")
        }

        if transitionModeValue == .gapless,
           canPreScheduleOnActiveDeck(nextSource: nextSource),
           case .nativeFile(let nextFile) = nextSource {
            let token = UUID()
            let nextFrames = AVAudioFramePosition(nextFile.length)
            activeDeck.scheduleSegment(
                nextFile,
                startingFrame: 0,
                frameCount: AVAudioFrameCount(nextFrames),
                at: nil,
                completionCallbackType: .dataPlayedBack
            ) { [weak self] _ in
                Task { await self?.handleSegmentCompleted(token: token) }
            }
            stagedNext = StagedNextTrack(
                url: url,
                source: nextSource,
                preScheduledToken: token,
                expectedActiveFrames: nextFrames
            )
            return
        }

        stagedNext = StagedNextTrack(
            url: url,
            source: nextSource,
            preScheduledToken: nil,
            expectedActiveFrames: 0
        )
        if !isCrossfading {
            connectDeckIfNeeded(activeDeckSlot.toggled, format: format)
        }
    }

    func canPreScheduleOnActiveDeck(nextSource: PlaybackSource) -> Bool {
        guard !isCrossfading, isScheduled, stagedNext?.preScheduledToken == nil else { return false }
        guard case .nativeFile(let activeFile) = source,
              case .nativeFile(let nextFile) = nextSource else {
            return false
        }
        return activeFile.processingFormat == nextFile.processingFormat
    }

    func reapplyStagedPreScheduleIfNeeded() {
        guard transitionModeValue == .gapless,
              let staged = stagedNext,
              case .nativeFile(let activeFile) = source,
              case .nativeFile(let nextFile) = staged.source,
              activeFile.processingFormat == nextFile.processingFormat else {
            return
        }
        let token = UUID()
        let nextFrames = AVAudioFramePosition(nextFile.length)
        activeDeck.scheduleSegment(
            nextFile,
            startingFrame: 0,
            frameCount: AVAudioFrameCount(nextFrames),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { await self?.handleSegmentCompleted(token: token) }
        }
        stagedNext = StagedNextTrack(
            url: staged.url,
            source: staged.source,
            preScheduledToken: token,
            expectedActiveFrames: nextFrames
        )
    }

    func handleSegmentCompleted(token: UUID) {
        if token == standbySegmentToken {
            if !isCrossfading, snapshotStatus == .playing, let staged = stagedNext {
                completeCrossfade(promoting: staged)
            }
            return
        }
        guard token == activeSegmentToken, snapshotStatus == .playing else { return }

        if isCrossfading {
            if let staged = stagedNext {
                completeCrossfade(promoting: staged)
            }
            return
        }

        if transitionModeValue == .gapless, let staged = stagedNext {
            promoteStagedTrackGapless(staged)
            return
        }

        tickerTask?.cancel()
        isScheduled = false
        pausedPositionSeconds = durationSecondsValue
        snapshotStatus = .finished
        yieldSnapshot()
    }

    private func promoteStagedTrackGapless(_ staged: StagedNextTrack) {
        stagedNext = nil
        if let preToken = staged.preScheduledToken {
            // Same-format fast path: activeDeck is already playing the pre-scheduled segment!
            deckSampleOffsetFrames += activeScheduledFrames
            activeSegmentToken = preToken
            activeScheduledFrames = staged.expectedActiveFrames
            source = staged.source
            currentURL = staged.url
            durationSecondsValue = staged.source.durationSeconds
            scheduledStartSeconds = 0
            pausedPositionSeconds = 0
            isScheduled = true
            transitionContinuation?.yield(.advancedToPreloaded(url: staged.url))
            yieldSnapshot()
            return
        }

        // Cross-format or extended-stream fallback: start standbyDeck cleanly without stopping engine.
        activeDeck.stop()
        let nextSlot = activeDeckSlot.toggled
        activeDeckSlot = nextSlot
        connectDeckIfNeeded(nextSlot, format: staged.source.processingFormat)
        activeDeck.volume = 1.0
        standbyDeck.volume = 0.0
        source = staged.source
        currentURL = staged.url
        durationSecondsValue = staged.source.durationSeconds
        scheduledStartSeconds = 0
        pausedPositionSeconds = 0
        deckSampleOffsetFrames = 0

        do {
            try schedulePlayback(fromSeconds: 0)
            if !engine.isRunning {
                try engine.start()
            }
            activeDeck.play()
            snapshotStatus = .playing
            transitionContinuation?.yield(.advancedToPreloaded(url: staged.url))
            yieldSnapshot()
        } catch {
            snapshotStatus = .failed(reason: "\(error)")
            yieldSnapshot()
        }
    }
}
