import Foundation
@testable import PanMusicCore

/// Actor-based recording engine used to validate the `AudioEngineProtocol`
/// contract and its validation rules without touching AVFoundation.
actor RecordingAudioEngine: AudioEngineProtocol {
    private(set) var snapshot: PlaybackSnapshot
    private var loadedURL: URL?
    private var eqGains: [Float] = [Float](repeating: 0, count: EQPreset.bandCount)
    private var continuation: AsyncStream<PlaybackSnapshot>.Continuation?

    init() {
        snapshot = PlaybackSnapshot()
    }

    func load(url: URL) async throws {
        guard url.isFileURL else {
            throw AudioEngineError.loadFailed(description: "unsupported URL scheme")
        }
        loadedURL = url
        snapshot = PlaybackSnapshot(status: .stopped, durationSeconds: 100)
    }

    func play() async throws {
        guard loadedURL != nil else { throw AudioEngineError.notLoaded }
        snapshot.status = .playing
        yieldSnapshot()
    }

    func pause() async {
        guard loadedURL != nil else { return }
        snapshot.status = .paused
        yieldSnapshot()
    }

    func stop() async {
        snapshot.status = .stopped
        snapshot.currentTimeSeconds = 0
        yieldSnapshot()
    }

    func seek(to seconds: Double) async throws {
        guard loadedURL != nil else { throw AudioEngineError.notLoaded }
        guard seconds >= 0, seconds <= snapshot.durationSeconds else {
            throw AudioEngineError.seekOutOfRange(seconds: seconds, duration: snapshot.durationSeconds)
        }
        snapshot.currentTimeSeconds = seconds
        yieldSnapshot()
    }

    func setRate(_ rate: Float) async throws {
        guard rate >= 0.5, rate <= 2.0 else { throw AudioEngineError.invalidRate(rate) }
        snapshot.rate = rate
        yieldSnapshot()
    }

    func setVolume(_ volume: Float) async throws {
        guard volume >= 0, volume <= 1 else { throw AudioEngineError.invalidVolume(volume) }
        snapshot.volume = volume
        yieldSnapshot()
    }

    func setEQGain(bandIndex: Int, gainDecibels: Float) async throws {
        guard bandIndex >= 0, bandIndex < EQPreset.bandCount else {
            throw AudioEngineError.invalidBandIndex(index: bandIndex, bandCount: EQPreset.bandCount)
        }
        guard EQPreset.gainRange.contains(gainDecibels) else {
            throw AudioEngineError.invalidGain(gain: gainDecibels, allowed: EQPreset.gainRange)
        }
        eqGains[bandIndex] = gainDecibels
    }

    func applyEQPreset(_ preset: EQPreset) async throws {
        for (index, gain) in preset.gains.enumerated() {
            try await setEQGain(bandIndex: index, gainDecibels: gain)
        }
    }

    func currentSnapshot() async -> PlaybackSnapshot {
        snapshot
    }

    func snapshotStream() -> AsyncStream<PlaybackSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: PlaybackSnapshot.self)
        continuation.yield(snapshot)
        self.continuation = continuation
        return stream
    }

    var currentTimeSeconds: Double {
        snapshot.currentTimeSeconds
    }

    var durationSeconds: Double {
        snapshot.durationSeconds
    }

    private func yieldSnapshot() {
        continuation?.yield(snapshot)
    }
}
