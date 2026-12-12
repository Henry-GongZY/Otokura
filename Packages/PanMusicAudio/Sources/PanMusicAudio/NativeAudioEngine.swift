import AVFAudio
import Foundation
import PanMusicCore

/// `AVAudioEngine`-based playback engine with dual-deck pre-scheduling for
/// gapless playback and configurable 1–10s crossfade transitions.
///
/// Graph: `(deckA, deckB) -> deckMixer -> AVAudioUnitTimePitch -> AVAudioUnitEQ(10 bands) -> mainMixerNode`.
public actor NativeAudioEngine: GaplessCrossfadeEngineProtocol {
    enum DeckSlot {
        case primary
        case secondary

        var toggled: DeckSlot {
            self == .primary ? .secondary : .primary
        }
    }

    enum PlaybackSource {
        case nativeFile(AVAudioFile)
        case decodedStream(any ExtendedAudioDecoderSession)

        var processingFormat: AVAudioFormat {
            switch self {
            case .nativeFile(let audioFile):
                return audioFile.processingFormat
            case .decodedStream(let session):
                return session.processingFormat
            }
        }

        var durationSeconds: Double {
            switch self {
            case .nativeFile(let audioFile):
                let rate = audioFile.processingFormat.sampleRate
                return rate > 0 ? Double(audioFile.length) / rate : 0
            case .decodedStream(let session):
                return session.info.durationSeconds
            }
        }
    }

    struct StagedNextTrack {
        let url: URL
        let source: PlaybackSource
        let preScheduledToken: UUID?
        let expectedActiveFrames: AVAudioFramePosition
    }

    let engine = AVAudioEngine()
    let deckA = AVAudioPlayerNode()
    let deckB = AVAudioPlayerNode()
    let deckMixer = AVAudioMixerNode()
    let timePitch = AVAudioUnitTimePitch()
    let eqUnit = AVAudioUnitEQ(numberOfBands: EQPreset.bandCount)
    let decoderRegistry: ExtendedAudioDecoderRegistry

    var activeDeckSlot: DeckSlot = .primary
    var connectedDeckFormats: [DeckSlot: AVAudioFormat] = [:]
    var activeDeck: AVAudioPlayerNode { activeDeckSlot == .primary ? deckA : deckB }
    var standbyDeck: AVAudioPlayerNode { activeDeckSlot == .primary ? deckB : deckA }

    var source: PlaybackSource?
    var currentURL: URL?
    var durationSecondsValue = 0.0
    var pausedPositionSeconds = 0.0
    var scheduledStartSeconds = 0.0
    var deckSampleOffsetFrames: AVAudioFramePosition = 0
    var activeScheduledFrames: AVAudioFramePosition = 0

    var rateValue: Float = 1.0
    var outputVolume: Float = 1.0
    var isScheduled = false
    var scheduleGeneration = 0
    var activeSegmentToken = UUID()
    var standbySegmentToken: UUID?
    var inFlightBuffers = 0
    var streamReachedEOF = false
    var snapshotStatus: PlaybackStatus = .idle

    var transitionModeValue: AudioTransitionMode = .gapless
    var crossfadeCurve: CrossfadeCurve = .equalPower
    var stagedNext: StagedNextTrack?
    var isCrossfading = false
    var crossfadeElapsed = 0.0
    var crossfadeTotalDuration = 0.0
    var crossfadeTask: Task<Void, Never>?
    var standbyInFlightBuffers = 0
    var standbyStreamReachedEOF = false
    var standbyGeneration = 0

    var continuation: AsyncStream<PlaybackSnapshot>.Continuation?
    var transitionContinuation: AsyncStream<AudioTransitionEvent>.Continuation?
    var tickerTask: Task<Void, Never>?

    /// Creates an engine backed by `decoderRegistry` for extended formats (defaults to `.shared`).
    public init(decoderRegistry: ExtendedAudioDecoderRegistry = .shared) {
        self.decoderRegistry = decoderRegistry
        engine.attach(deckA)
        engine.attach(deckB)
        engine.attach(deckMixer)
        engine.attach(timePitch)
        engine.attach(eqUnit)
        engine.connect(deckA, to: deckMixer, format: nil)
        engine.connect(deckB, to: deckMixer, format: nil)
        engine.connect(deckMixer, to: timePitch, format: nil)
        engine.connect(timePitch, to: eqUnit, format: nil)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: nil)
        deckA.volume = 1.0
        deckB.volume = 0.0
        Self.configureBands(eqUnit)
    }

    deinit {
        tickerTask?.cancel()
        crossfadeTask?.cancel()
    }

    private static func configureBands(_ eqUnit: AVAudioUnitEQ) {
        for (index, band) in eqUnit.bands.enumerated() {
            guard index < EQPreset.standardFrequenciesHz.count else { continue }
            band.filterType = .parametric
            band.frequency = EQPreset.standardFrequenciesHz[index]
            band.bandwidth = 1.0
            band.gain = 0
        }
    }

    // MARK: - Loading & Transport

    public func load(url: URL) async throws {
        teardownPlayback()
        let loadedSource = try openSource(for: url)
        let format = loadedSource.processingFormat
        let duration = loadedSource.durationSeconds
        guard format.sampleRate > 0, duration > 0 else {
            throw AudioEngineError.loadFailed(description: "Empty or invalid audio file")
        }

        source = loadedSource
        currentURL = url
        durationSecondsValue = duration

        connectDeckIfNeeded(activeDeckSlot, format: format)
        activeDeck.volume = 1.0
        standbyDeck.volume = 0.0
        deckMixer.outputVolume = outputVolume
        engine.prepare()
        pausedPositionSeconds = 0
        scheduledStartSeconds = 0
        deckSampleOffsetFrames = 0
        try schedulePlayback(fromSeconds: 0)
        snapshotStatus = .stopped
        yieldSnapshot()
    }

    public func play() async throws {
        guard source != nil else { throw AudioEngineError.notLoaded }
        do {
            if !engine.isRunning {
                try engine.start()
            }
        } catch {
            throw AudioEngineError.loadFailed(description: "Engine start failed: \(error)")
        }
        if !isScheduled {
            pausedPositionSeconds = 0
            scheduledStartSeconds = 0
            deckSampleOffsetFrames = 0
            try schedulePlayback(fromSeconds: 0)
        }
        activeDeck.play()
        if isCrossfading {
            standbyDeck.play()
            resumeCrossfadeTaskIfNeeded()
        }
        snapshotStatus = .playing
        startTicker()
        yieldSnapshot()
    }

    public func pause() async {
        guard source != nil else { return }
        activeDeck.pause()
        if isCrossfading {
            standbyDeck.pause()
            crossfadeTask?.cancel()
            crossfadeTask = nil
        }
        if snapshotStatus == .playing {
            pausedPositionSeconds = currentTimeSeconds
            snapshotStatus = .paused
            tickerTask?.cancel()
            yieldSnapshot()
        }
    }

    public func stop() async {
        guard source != nil else { return }
        cancelCrossfade(restoreActiveVolume: true)
        activeDeck.stop()
        standbyDeck.stop()
        tickerTask?.cancel()
        scheduleGeneration += 1
        standbyGeneration += 1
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
        snapshotStatus = .stopped
        yieldSnapshot()
    }

    public func seek(to seconds: Double) async throws {
        guard source != nil else { throw AudioEngineError.notLoaded }
        guard seconds >= 0, seconds <= durationSecondsValue else {
            throw AudioEngineError.seekOutOfRange(seconds: seconds, duration: durationSecondsValue)
        }
        let wasPlaying = snapshotStatus == .playing
        cancelCrossfade(restoreActiveVolume: true)
        try schedulePlayback(fromSeconds: seconds)
        reapplyStagedPreScheduleIfNeeded()
        pausedPositionSeconds = seconds
        if wasPlaying {
            do {
                if !engine.isRunning {
                    try engine.start()
                }
                activeDeck.play()
            } catch {
                throw AudioEngineError.loadFailed(description: "Engine restart failed: \(error)")
            }
        }
        yieldSnapshot()
    }

    // MARK: - Observation

    public func currentSnapshot() async -> PlaybackSnapshot {
        makeSnapshot()
    }

    public func snapshotStream() async -> AsyncStream<PlaybackSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackSnapshot.self)
        self.continuation = continuation
        continuation.yield(makeSnapshot())
        return stream
    }

    public var currentTimeSeconds: Double {
        guard source != nil else { return 0 }
        if snapshotStatus == .playing,
           let nodeTime = activeDeck.lastRenderTime,
           let playerTime = activeDeck.playerTime(forNodeTime: nodeTime),
           playerTime.sampleRate > 0 {
            let effectiveRate = Double(max(rateValue, 0.05))
            let relativeSamples = max(0, playerTime.sampleTime - deckSampleOffsetFrames)
            let position = scheduledStartSeconds
                + Double(relativeSamples) / (playerTime.sampleRate * effectiveRate)
            return min(max(position, 0), durationSecondsValue)
        }
        return pausedPositionSeconds
    }

    public var durationSeconds: Double {
        durationSecondsValue
    }
}
