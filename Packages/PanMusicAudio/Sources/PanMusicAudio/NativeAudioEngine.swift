import AVFAudio
import Foundation
import PanMusicCore

/// `AVAudioEngine`-based playback engine.
///
/// Graph: `AVAudioPlayerNode -> AVAudioUnitTimePitch -> AVAudioUnitEQ(10
/// parametric bands, 32 Hz ... 16 kHz) -> mainMixerNode`. Implements the
/// `AudioEngineProtocol` contract with seek/rate/EQ validation, snapshot
/// publishing and natural-finish detection.
public actor NativeAudioEngine: AudioEngineProtocol {
    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let timePitch = AVAudioUnitTimePitch()
    private let eqUnit = AVAudioUnitEQ(numberOfBands: EQPreset.bandCount)

    private var file: AVAudioFile?
    private var durationSecondsValue = 0.0
    private var pausedPositionSeconds = 0.0
    private var scheduledStartSeconds = 0.0
    private var rateValue: Float = 1.0
    private var isScheduled = false
    private var scheduleGeneration = 0
    private var snapshotStatus: PlaybackStatus = .idle
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?
    private var tickerTask: Task<Void, Never>?

    public init() {
        engine.attach(playerNode)
        engine.attach(timePitch)
        engine.attach(eqUnit)
        engine.connect(playerNode, to: timePitch, format: nil)
        engine.connect(timePitch, to: eqUnit, format: nil)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: nil)
        Self.configureBands(eqUnit)
    }

    deinit {
        tickerTask?.cancel()
    }

    /// Configures the 10 parametric bands at the standard center frequencies.
    private static func configureBands(_ eqUnit: AVAudioUnitEQ) {
        for (index, band) in eqUnit.bands.enumerated() {
            guard index < EQPreset.standardFrequenciesHz.count else { continue }
            band.filterType = .parametric
            band.frequency = EQPreset.standardFrequenciesHz[index]
            band.bandwidth = 1.0
            band.gain = 0
        }
    }

    // MARK: - Loading

    public func load(url: URL) async throws {
        teardownPlayback()
        do {
            let audioFile = try AVAudioFile(forReading: url)
            let sampleRate = audioFile.processingFormat.sampleRate
            guard sampleRate > 0, audioFile.length > 0 else {
                throw AudioEngineError.loadFailed(description: "Empty or invalid audio file")
            }
            file = audioFile
            durationSecondsValue = Double(audioFile.length) / sampleRate
        } catch let error as AudioEngineError {
            throw error
        } catch {
            throw AudioEngineError.loadFailed(description: "\(error)")
        }

        // Reconnect the graph in the file's native format, then schedule.
        guard let audioFile = file else { return }
        engine.connect(playerNode, to: timePitch, format: audioFile.processingFormat)
        engine.connect(timePitch, to: eqUnit, format: audioFile.processingFormat)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: audioFile.processingFormat)
        engine.prepare()
        pausedPositionSeconds = 0
        scheduledStartSeconds = 0
        scheduleSegment(fromSeconds: 0)
        snapshotStatus = .stopped
        yieldSnapshot()
    }

    // MARK: - Transport

    public func play() async throws {
        guard file != nil else { throw AudioEngineError.notLoaded }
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
            scheduleSegment(fromSeconds: 0)
        }
        playerNode.play()
        snapshotStatus = .playing
        startTicker()
        yieldSnapshot()
    }

    public func pause() async {
        guard file != nil else { return }
        playerNode.pause()
        if snapshotStatus == .playing {
            pausedPositionSeconds = currentTimeSeconds
            snapshotStatus = .paused
            tickerTask?.cancel()
            yieldSnapshot()
        }
    }

    public func stop() async {
        guard file != nil else { return }
        playerNode.stop()
        tickerTask?.cancel()
        isScheduled = false
        pausedPositionSeconds = 0
        scheduledStartSeconds = 0
        snapshotStatus = .stopped
        yieldSnapshot()
    }

    public func seek(to seconds: Double) async throws {
        guard file != nil else { throw AudioEngineError.notLoaded }
        guard seconds >= 0, seconds <= durationSecondsValue else {
            throw AudioEngineError.seekOutOfRange(seconds: seconds, duration: durationSecondsValue)
        }
        let wasPlaying = snapshotStatus == .playing
        scheduleSegment(fromSeconds: seconds)
        pausedPositionSeconds = seconds
        if wasPlaying {
            do {
                if !engine.isRunning {
                    try engine.start()
                }
                playerNode.play()
            } catch {
                throw AudioEngineError.loadFailed(description: "Engine restart failed: \(error)")
            }
        }
        yieldSnapshot()
    }

    // MARK: - Parameters

    public func setRate(_ rate: Float) async throws {
        guard rate >= 0.5, rate <= 2.0 else { throw AudioEngineError.invalidRate(rate) }
        rateValue = rate
        timePitch.rate = rate
        yieldSnapshot()
    }

    public func setVolume(_ volume: Float) async throws {
        guard volume >= 0, volume <= 1 else { throw AudioEngineError.invalidVolume(volume) }
        playerNode.volume = volume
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
        guard file != nil else { return 0 }
        if snapshotStatus == .playing,
           let nodeTime = playerNode.lastRenderTime,
           let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
           playerTime.sampleRate > 0 {
            let effectiveRate = Double(max(rateValue, 0.05))
            let position = scheduledStartSeconds
                + Double(playerTime.sampleTime) / (playerTime.sampleRate * effectiveRate)
            return min(max(position, 0), durationSecondsValue)
        }
        return pausedPositionSeconds
    }

    public var durationSeconds: Double {
        durationSecondsValue
    }

    // MARK: - Internals

    private func makeSnapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(
            status: snapshotStatus,
            currentTimeSeconds: currentTimeSeconds,
            durationSeconds: durationSecondsValue,
            rate: rateValue,
            volume: playerNode.volume)
    }

    private func teardownPlayback() {
        playerNode.stop()
        engine.stop()
        tickerTask?.cancel()
        file = nil
        isScheduled = false
        pausedPositionSeconds = 0
        scheduledStartSeconds = 0
    }

    /// Schedules the remaining file content starting at `seconds`.
    private func scheduleSegment(fromSeconds seconds: Double) {
        guard let audioFile = file else { return }
        let sampleRate = audioFile.processingFormat.sampleRate
        let totalFrames = AVAudioFramePosition(audioFile.length)
        let startFrame = min(max(AVAudioFramePosition(seconds * sampleRate), 0), totalFrames)
        let frameCount = totalFrames - startFrame
        scheduleGeneration += 1
        isScheduled = frameCount > 0
        scheduledStartSeconds = seconds
        guard frameCount > 0 else { return }

        let generation = scheduleGeneration
        playerNode.scheduleSegment(
            audioFile,
            startingFrame: startFrame,
            frameCount: AVAudioFrameCount(frameCount),
            at: nil,
            completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { await self?.playbackFinishedIfCurrent(generation: generation) }
            }
        playerNode.prepare(withFrameCount: AVAudioFrameCount(frameCount))
    }

    private func playbackFinishedIfCurrent(generation: Int) {
        guard generation == scheduleGeneration, snapshotStatus == .playing else { return }
        tickerTask?.cancel()
        isScheduled = false
        pausedPositionSeconds = durationSecondsValue
        snapshotStatus = .finished
        yieldSnapshot()
    }

    private func startTicker() {
        tickerTask?.cancel()
        tickerTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self else { break }
                await self.emitProgressTick()
            }
        }
    }

    private func emitProgressTick() {
        guard snapshotStatus == .playing else { return }
        yieldSnapshot()
    }

    private func yieldSnapshot() {
        continuation?.yield(makeSnapshot())
    }
}
