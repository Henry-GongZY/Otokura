import AVFAudio
import Foundation
import PanMusicCore

// MARK: - Parameters, Scheduling & PCM buffer streaming pipeline

extension NativeAudioEngine {
    static let maxInFlightBuffers = 3
    static let streamChunkFrames: AVAudioFrameCount = 8_192

    public func setRate(_ rate: Float) async throws {
        guard rate >= 0.5, rate <= 2.0 else { throw AudioEngineError.invalidRate(rate) }
        rateValue = rate
        timePitch.rate = rate
        yieldSnapshot()
    }

    public func setVolume(_ volume: Float) async throws {
        guard volume >= 0, volume <= 1 else { throw AudioEngineError.invalidVolume(volume) }
        outputVolume = volume
        deckMixer.outputVolume = volume
        yieldSnapshot()
    }

    public func setEQGain(bandIndex: Int, gainDecibels: Float) async throws {
        guard bandIndex >= 0, bandIndex < EQPreset.bandCount else {
            throw AudioEngineError.invalidBandIndex(index: bandIndex, bandCount: EQPreset.bandCount)
        }
        guard EQPreset.gainRange.contains(gainDecibels) else {
            throw AudioEngineError.invalidGain(gain: gainDecibels, allowed: EQPreset.gainRange)
        }
        eqUnit.bands[bandIndex].gain = gainDecibels
    }

    public func applyEQPreset(_ preset: EQPreset) async throws {
        for (index, gain) in preset.gains.enumerated() {
            try await setEQGain(bandIndex: index, gainDecibels: gain)
        }
    }

    func openSource(for url: URL) throws -> PlaybackSource {
        if decoderRegistry.shouldHandle(url: url) {
            let session = try decoderRegistry.openSession(url: url)
            return .decodedStream(session)
        }
        do {
            let audioFile = try AVAudioFile(forReading: url)
            return .nativeFile(audioFile)
        } catch let nativeError {
            if let session = try? decoderRegistry.openSession(url: url) {
                return .decodedStream(session)
            }
            throw AudioEngineError.loadFailed(description: "\(nativeError)")
        }
    }

    func connectDeckIfNeeded(_ slot: DeckSlot, format: AVAudioFormat) {
        if connectedDeckFormats[slot] == format { return }
        let node = slot == .primary ? deckA : deckB
        engine.connect(node, to: deckMixer, format: format)
        connectedDeckFormats[slot] = format
    }

    func makeSnapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(
            status: snapshotStatus,
            currentTimeSeconds: currentTimeSeconds,
            durationSeconds: durationSecondsValue,
            rate: rateValue,
            volume: outputVolume)
    }

    func teardownPlayback() {
        cancelCrossfade(restoreActiveVolume: false)
        deckA.stop()
        deckB.stop()
        engine.stop()
        tickerTask?.cancel()
        scheduleGeneration += 1
        standbyGeneration += 1
        source = nil
        currentURL = nil
        stagedNext = nil
        activeSegmentToken = UUID()
        standbySegmentToken = nil
        inFlightBuffers = 0
        standbyInFlightBuffers = 0
        streamReachedEOF = false
        standbyStreamReachedEOF = false
        isScheduled = false
        pausedPositionSeconds = 0
        scheduledStartSeconds = 0
        deckSampleOffsetFrames = 0
        activeScheduledFrames = 0
        deckA.volume = 1.0
        deckB.volume = 0.0
    }

    func yieldSnapshot() {
        continuation?.yield(makeSnapshot())
    }

    /// Schedules playback starting at `seconds` for either native files or extended PCM streams.
    func schedulePlayback(fromSeconds seconds: Double) throws {
        guard let source else { return }
        switch source {
        case .nativeFile(let audioFile):
            scheduleNativeSegment(audioFile, fromSeconds: seconds)
        case .decodedStream(let session):
            try scheduleDecodedStream(session, fromSeconds: seconds)
        }
    }

    private func scheduleNativeSegment(_ audioFile: AVAudioFile, fromSeconds seconds: Double) {
        let sampleRate = audioFile.processingFormat.sampleRate
        let totalFrames = AVAudioFramePosition(audioFile.length)
        let startFrame = min(max(AVAudioFramePosition(seconds * sampleRate), 0), totalFrames)
        let frameCount = totalFrames - startFrame

        activeDeck.stop()
        deckSampleOffsetFrames = 0
        scheduleGeneration += 1
        activeSegmentToken = UUID()
        inFlightBuffers = 0
        streamReachedEOF = false
        isScheduled = frameCount > 0
        activeScheduledFrames = frameCount
        scheduledStartSeconds = seconds
        guard frameCount > 0 else { return }

        let token = activeSegmentToken
        activeDeck.scheduleSegment(
            audioFile,
            startingFrame: startFrame,
            frameCount: AVAudioFrameCount(frameCount),
            at: nil,
            completionCallbackType: .dataPlayedBack
        ) { [weak self] _ in
            Task { await self?.handleSegmentCompleted(token: token) }
        }
        activeDeck.prepare(withFrameCount: AVAudioFrameCount(frameCount))
    }

    private func scheduleDecodedStream(
        _ session: any ExtendedAudioDecoderSession,
        fromSeconds seconds: Double
    ) throws {
        let sampleRate = session.processingFormat.sampleRate
        let startFrame = min(max(AVAudioFramePosition(seconds * sampleRate), 0), session.info.totalFrames)

        activeDeck.stop()
        deckSampleOffsetFrames = 0
        scheduleGeneration += 1
        activeSegmentToken = UUID()
        inFlightBuffers = 0
        streamReachedEOF = false
        activeScheduledFrames = max(0, session.info.totalFrames - startFrame)
        scheduledStartSeconds = seconds

        try session.seek(toFrame: startFrame)
        let token = activeSegmentToken
        try pumpDecodedBuffers(session: session, generation: scheduleGeneration, token: token)
    }

    private func pumpDecodedBuffers(
        session: any ExtendedAudioDecoderSession,
        generation: Int,
        token: UUID
    ) throws {
        guard generation == scheduleGeneration, token == activeSegmentToken else { return }
        while inFlightBuffers < Self.maxInFlightBuffers && !streamReachedEOF {
            guard let buffer = try session.readNextBuffer(frameCapacity: Self.streamChunkFrames),
                  buffer.frameLength > 0 else {
                streamReachedEOF = true
                break
            }
            inFlightBuffers += 1
            activeDeck.scheduleBuffer(
                buffer,
                completionCallbackType: .dataPlayedBack
            ) { [weak self] _ in
                Task { await self?.decodedBufferCompleted(generation: generation, token: token) }
            }
        }
        isScheduled = inFlightBuffers > 0
    }

    func decodedBufferCompleted(generation: Int, token: UUID) {
        guard generation == scheduleGeneration, token == activeSegmentToken else { return }
        inFlightBuffers = max(0, inFlightBuffers - 1)
        if case .decodedStream(let session) = source {
            try? pumpDecodedBuffers(session: session, generation: generation, token: token)
        }
        if streamReachedEOF && inFlightBuffers == 0 {
            handleSegmentCompleted(token: token)
        }
    }

    func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                let intervalNs: UInt64 = (await self?.shouldUseHighFrequencyTicker() ?? false)
                    ? 100_000_000
                    : 500_000_000
                try? await Task.sleep(nanoseconds: intervalNs)
                guard let self else { break }
                await self.emitProgressTick()
            }
        }
    }

    func emitProgressTick() {
        guard snapshotStatus == .playing else { return }
        checkCrossfadeTriggerIfNeeded()
        yieldSnapshot()
    }
}
