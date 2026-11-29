import Foundation

/// Errors surfaced by audio engine implementations for contract violations.
public enum AudioEngineError: Error, Hashable, Sendable {
    case notLoaded
    case invalidRate(Float)
    case invalidVolume(Float)
    case invalidBandIndex(index: Int, bandCount: Int)
    case invalidGain(gain: Float, allowed: ClosedRange<Float>)
    case seekOutOfRange(seconds: Double, duration: Double)
    case loadFailed(description: String)
}

/// Contract of the native playback engine (implemented by `NativeAudioEngine`
/// in `PanMusicAudio` on top of `AVAudioEngine`).
public protocol AudioEngineProtocol: Sendable {
    /// Loads the audio file at `url` (a local file URL or the local streaming
    /// proxy URL for remote tracks).
    func load(url: URL) async throws

    func play() async throws
    func pause() async
    func stop() async

    /// Seeks to `seconds` from the start of the loaded asset.
    func seek(to seconds: Double) async throws

    /// Playback rate; must be within [0.5, 2.0].
    func setRate(_ rate: Float) async throws

    /// Master volume; must be within [0, 1].
    func setVolume(_ volume: Float) async throws

    /// Sets the gain of EQ band `bandIndex` (0-based) to `gainDecibels`,
    /// which must be within `EQPreset.gainRange`.
    func setEQGain(bandIndex: Int, gainDecibels: Float) async throws

    /// Applies every gain of `preset` in one pass.
    func applyEQPreset(_ preset: EQPreset) async throws

    /// Current instantaneous playback snapshot.
    func currentSnapshot() async -> PlaybackSnapshot

    /// A stream of snapshots suitable for polling-free UI updates.
    func snapshotStream() async -> AsyncStream<PlaybackSnapshot>

    var currentTimeSeconds: Double { get async }
    var durationSeconds: Double { get async }
}
