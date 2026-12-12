import AVFAudio
import Foundation
import PanMusicCore

// MARK: - Crossfade deck scheduling & envelope ramping

extension NativeAudioEngine {
    func shouldUseHighFrequencyTicker() -> Bool {
        transitionModeValue.crossfadeDurationSeconds != nil && stagedNext != nil
    }

    func checkCrossfadeTriggerIfNeeded() {
        guard !isCrossfading,
              snapshotStatus == .playing,
              let configured = transitionModeValue.crossfadeDurationSeconds,
              let staged = stagedNext else {
            return
        }
        let fadeDuration = effectiveCrossfadeDuration(
            configured: configured,
            currentDuration: durationSecondsValue,
            nextDuration: staged.source.durationSeconds
        )
        guard fadeDuration > 0 else { return }
        let triggerAt = max(0, durationSecondsValue - fadeDuration)
        guard currentTimeSeconds >= triggerAt else { return }
        startCrossfade(to: staged, duration: fadeDuration)
    }

    func effectiveCrossfadeDuration(
        configured: Double,
        currentDuration: Double,
        nextDuration: Double
    ) -> Double {
        let maxSafe = min(currentDuration * 0.5, nextDuration * 0.5)
        guard maxSafe > 0.05 else { return 0 }
        return min(configured, maxSafe)
    }

    private func startCrossfade(to staged: StagedNextTrack, duration: Double) {
        let nextSlot = activeDeckSlot.toggled
        connectDeckIfNeeded(nextSlot, format: staged.source.processingFormat)
        standbyDeck.stop()
        standbyDeck.volume = 0.0
        standbyGeneration += 1
        standbyInFlightBuffers = 0
        standbyStreamReachedEOF = false

        let token = UUID()
        standbySegmentToken = token
        do {
            try scheduleOnStandbyDeck(staged.source, generation: standbyGeneration, token: token)
            if !engine.isRunning {
                try engine.start()
            }
            standbyDeck.play()
        } catch {
            standbySegmentToken = nil
            return
        }

        isCrossfading = true
        crossfadeElapsed = 0
        crossfadeTotalDuration = duration
        resumeCrossfadeTaskIfNeeded()
    }

    private func scheduleOnStandbyDeck(
        _ nextSource: PlaybackSource,
        generation: Int,
        token: UUID
    ) throws {
        switch nextSource {
        case .nativeFile(let audioFile):
            let frames = AVAudioFrameCount(audioFile.length)
            standbyDeck.scheduleSegment(
                audioFile,
                startingFrame: 0,
                frameCount: frames,
                at: nil,
                completionCallbackType: .dataPlayedBack
            ) { [weak self] _ in
                Task { await self?.handleSegmentCompleted(token: token) }
            }
            standbyDeck.prepare(withFrameCount: frames)
        case .decodedStream(let session):
            try session.seek(toFrame: 0)
            try pumpStandbyBuffers(session: session, generation: generation, token: token)
        }
    }

    private func pumpStandbyBuffers(
        session: any ExtendedAudioDecoderSession,
        generation: Int,
        token: UUID
    ) throws {
        guard generation == standbyGeneration, token == standbySegmentToken else { return }
        while standbyInFlightBuffers < Self.maxInFlightBuffers && !standbyStreamReachedEOF {
            guard let buffer = try session.readNextBuffer(frameCapacity: Self.streamChunkFrames),
                  buffer.frameLength > 0 else {
                standbyStreamReachedEOF = true
                break
            }
            standbyInFlightBuffers += 1
            standbyDeck.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { await self?.deckBufferCompleted(token: token) }
            }
        }
    }

    private func deckBufferCompleted(token: UUID) {
        if token == activeSegmentToken {
            inFlightBuffers = max(0, inFlightBuffers - 1)
            if !streamReachedEOF, case .decodedStream(let session) = source {
                try? pumpActiveStreamBuffers(session: session, token: token)
            }
            if streamReachedEOF && inFlightBuffers == 0 {
                handleSegmentCompleted(token: token)
            }
            return
        }
        guard token == standbySegmentToken else { return }
        standbyInFlightBuffers = max(0, standbyInFlightBuffers - 1)
        if !standbyStreamReachedEOF, let staged = stagedNext, case .decodedStream(let session) = staged.source {
            try? pumpStandbyBuffers(session: session, generation: standbyGeneration, token: token)
        }
        if standbyStreamReachedEOF && standbyInFlightBuffers == 0 {
            handleSegmentCompleted(token: token)
        }
    }

    private func pumpActiveStreamBuffers(
        session: any ExtendedAudioDecoderSession,
        token: UUID
    ) throws {
        guard token == activeSegmentToken else { return }
        while inFlightBuffers < Self.maxInFlightBuffers && !streamReachedEOF {
            guard let buffer = try session.readNextBuffer(frameCapacity: Self.streamChunkFrames),
                  buffer.frameLength > 0 else {
                streamReachedEOF = true
                break
            }
            inFlightBuffers += 1
            activeDeck.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { await self?.deckBufferCompleted(token: token) }
            }
        }
    }

    func resumeCrossfadeTaskIfNeeded() {
        guard isCrossfading, crossfadeTask == nil else { return }
        crossfadeTask = Task { [weak self] in
            let stepSeconds = 0.05
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self else { break }
                let done = await self.advanceCrossfade(stepSeconds: stepSeconds)
                if done { break }
            }
        }
    }

    private func advanceCrossfade(stepSeconds: Double) -> Bool {
        guard isCrossfading, snapshotStatus == .playing, let staged = stagedNext else {
            return true
        }
        crossfadeElapsed += stepSeconds
        let progress = crossfadeTotalDuration > 0 ? min(crossfadeElapsed / crossfadeTotalDuration, 1.0) : 1.0
        let gains = CrossfadeCurve.gains(progress: progress, curve: crossfadeCurve)
        activeDeck.volume = gains.outgoing
        standbyDeck.volume = gains.incoming

        if progress >= 1.0 {
            completeCrossfade(promoting: staged)
            return true
        }
        return false
    }

    func completeCrossfade(promoting staged: StagedNextTrack) {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        isCrossfading = false
        let elapsedOnStandby = crossfadeElapsed
        crossfadeElapsed = 0
        crossfadeTotalDuration = 0

        activeDeck.stop()
        activeDeck.volume = 0.0

        let promotedToken = standbySegmentToken ?? UUID()
        standbySegmentToken = nil
        activeDeckSlot = activeDeckSlot.toggled
        activeDeck.volume = 1.0
        stagedNext = nil

        scheduleGeneration += 1
        activeSegmentToken = promotedToken
        inFlightBuffers = standbyInFlightBuffers
        streamReachedEOF = standbyStreamReachedEOF
        standbyInFlightBuffers = 0
        standbyStreamReachedEOF = false
        deckSampleOffsetFrames = 0
        source = staged.source
        currentURL = staged.url
        durationSecondsValue = staged.source.durationSeconds
        scheduledStartSeconds = 0
        pausedPositionSeconds = min(elapsedOnStandby, durationSecondsValue)
        isScheduled = true

        transitionContinuation?.yield(.advancedToPreloaded(url: staged.url))
        yieldSnapshot()
    }

    func cancelCrossfade(restoreActiveVolume: Bool) {
        crossfadeTask?.cancel()
        crossfadeTask = nil
        if isCrossfading {
            isCrossfading = false
            crossfadeElapsed = 0
            crossfadeTotalDuration = 0
            standbyGeneration += 1
            standbySegmentToken = nil
            standbyDeck.stop()
            standbyDeck.volume = 0.0
        }
        if restoreActiveVolume {
            activeDeck.volume = 1.0
        }
    }
}
