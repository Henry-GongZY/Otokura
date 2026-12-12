import Foundation
import PanMusicCore
@testable import PanMusicAudio

/// Deterministic in-memory engine used to drive coordinator tests quickly.
actor MockPlaybackEngine: GaplessCrossfadeEngineProtocol {
    private(set) var loadedURL: URL?
    private(set) var preloadedNextURL: URL?
    private(set) var transitionMode: AudioTransitionMode = .gapless
    private(set) var prepareNextHistory: [URL?] = []
    private(set) var status: PlaybackStatus = .idle
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private var defaultDuration: Double = 10
    private(set) var rate: Float = 1
    private(set) var volume: Float = 1
    private(set) var seekCount = 0
    private(set) var playCount = 0
    private(set) var loadCount = 0
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?
    private var transitionContinuation: AsyncStream<AudioTransitionEvent>.Continuation?

    func load(url: URL) async throws {
        loadedURL = url
        loadCount += 1
        status = .stopped
        position = 0
        duration = defaultDuration
        yield()
    }

    func play() async throws {
        playCount += 1
        status = .playing
        yield()
    }

    func pause() async {
        status = .paused
        yield()
    }

    func stop() async {
        status = .stopped
        position = 0
        yield()
    }

    func seek(to seconds: Double) async throws {
        position = seconds
        seekCount += 1
        yield()
    }

    func setRate(_ newRate: Float) async throws {
        rate = newRate
        yield()
    }

    func setVolume(_ newVolume: Float) async throws {
        volume = newVolume
        yield()
    }

    func setEQGain(bandIndex: Int, gainDecibels: Float) async throws {
        guard bandIndex >= 0, bandIndex < EQPreset.bandCount else {
            throw AudioEngineError.invalidBandIndex(index: bandIndex, bandCount: EQPreset.bandCount)
        }
        guard EQPreset.gainRange.contains(gainDecibels) else {
            throw AudioEngineError.invalidGain(gain: gainDecibels, allowed: EQPreset.gainRange)
        }
    }

    func applyEQPreset(_ preset: EQPreset) async throws {
        for (index, gain) in preset.gains.enumerated() {
            try await setEQGain(bandIndex: index, gainDecibels: gain)
        }
    }

    func currentSnapshot() async -> PlaybackSnapshot {
        makeSnapshot()
    }

    func snapshotStream() async -> AsyncStream<PlaybackSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackSnapshot.self)
        self.continuation = continuation
        continuation.yield(makeSnapshot())
        return stream
    }

    func setTransitionMode(_ mode: AudioTransitionMode) async throws {
        try mode.validate()
        transitionMode = mode
        if mode == .off {
            preloadedNextURL = nil
        }
    }

    func prepareNext(url: URL?) async throws {
        preloadedNextURL = url
        prepareNextHistory.append(url)
    }

    func transitionEventStream() async -> AsyncStream<AudioTransitionEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioTransitionEvent.self)
        self.transitionContinuation = continuation
        return stream
    }

    var currentTimeSeconds: Double {
        position
    }

    var durationSeconds: Double {
        duration
    }

    // MARK: - Test hooks

    /// Simulates the engine finishing the current track naturally.
    func finish() {
        status = .finished
        position = duration
        yield()
    }

    func setDefaultDuration(_ seconds: Double) {
        defaultDuration = seconds
    }

    /// Simulates the engine seamlessly transitioning to the staged next URL.
    func simulateTransitionToPreloaded() {
        guard let next = preloadedNextURL else { return }
        loadedURL = next
        preloadedNextURL = nil
        position = 0
        duration = defaultDuration
        status = .playing
        yield()
        transitionContinuation?.yield(.advancedToPreloaded(url: next))
    }

    func advance(to seconds: Double) {
        position = seconds
        yield()
    }

    // MARK: - Internals

    private func makeSnapshot() -> PlaybackSnapshot {
        PlaybackSnapshot(
            status: status,
            currentTimeSeconds: position,
            durationSeconds: duration,
            rate: rate,
            volume: volume)
    }

    private func yield() {
        continuation?.yield(makeSnapshot())
    }
}

/// Polls on the main actor until `condition` holds or the timeout elapses.
@MainActor
func waitUntilMainActor(timeout: TimeInterval = 3, _ condition: @MainActor () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(nanoseconds: 20_000_000)
    }
    return await condition()
}
