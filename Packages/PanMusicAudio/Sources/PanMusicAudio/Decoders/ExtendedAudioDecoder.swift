import AVFAudio
import Foundation
import PanMusicCore

/// Extended audio formats not handled directly by `AVAudioFile` on iOS/macOS.
public enum ExtendedAudioFormat: String, CaseIterable, Hashable, Sendable {
    case oggVorbis
    case opus
    case ape
    case wavPack

    /// Maps to the canonical `PanMusicCore.AudioFormat` value.
    public var coreAudioFormat: AudioFormat {
        switch self {
        case .oggVorbis: return .ogg
        case .opus: return .opus
        case .ape: return .ape
        case .wavPack: return .wavPack
        }
    }

    /// Best-effort mapping from file extension when magic bytes are unavailable.
    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "ogg", "oga":
            self = .oggVorbis
        case "opus":
            self = .opus
        case "ape":
            self = .ape
        case "wv":
            self = .wavPack
        default:
            return nil
        }
    }
}

/// Stream metadata parsed from an extended audio container header.
public struct DecodedAudioStreamInfo: Hashable, Sendable {
    public let format: ExtendedAudioFormat
    public let sampleRate: Double
    public let channelCount: AVAudioChannelCount
    public let bitDepth: Int?
    public let totalFrames: AVAudioFramePosition

    public init(
        format: ExtendedAudioFormat,
        sampleRate: Double,
        channelCount: AVAudioChannelCount,
        bitDepth: Int? = nil,
        totalFrames: AVAudioFramePosition
    ) {
        self.format = format
        self.sampleRate = sampleRate
        self.channelCount = channelCount
        self.bitDepth = bitDepth
        self.totalFrames = totalFrames
    }

    /// Total duration in seconds derived from `totalFrames / sampleRate`.
    public var durationSeconds: Double {
        guard sampleRate > 0, totalFrames > 0 else { return 0 }
        return Double(totalFrames) / sampleRate
    }
}

/// Stateful PCM decoding session bridging an extended audio format into
/// `AVAudioPCMBuffer` chunks for `AVAudioEngine`.
public protocol ExtendedAudioDecoderSession: AnyObject {
    /// Parsed stream metadata (sample rate, channels, total frames, format).
    var info: DecodedAudioStreamInfo { get }
    /// Standard linear PCM `AVAudioFormat` produced by `readNextBuffer(frameCapacity:)`.
    var processingFormat: AVAudioFormat { get }
    /// Next output frame index to be read.
    var currentFrame: AVAudioFramePosition { get }

    /// Repositions the decoder to `frame` (clamped to valid bounds by the session).
    func seek(toFrame frame: AVAudioFramePosition) throws

    /// Decodes up to `frameCapacity` PCM frames, returning `nil` at end of stream.
    func readNextBuffer(frameCapacity: AVAudioFrameCount) throws -> AVAudioPCMBuffer?
}

/// Pluggable factory opening `ExtendedAudioDecoderSession` instances for one
/// or more extended audio formats (e.g. Ogg/Opus, Vorbis, APE, WavPack).
public protocol ExtendedAudioDecoderFactory: Sendable {
    /// Formats this factory knows how to decode.
    var supportedFormats: Set<ExtendedAudioFormat> { get }

    /// Returns `true` if this factory can decode `url` given `detectedFormat`.
    func canOpen(url: URL, detectedFormat: ExtendedAudioFormat) -> Bool

    /// Opens a streaming PCM decoder session for `url`.
    func open(url: URL) throws -> any ExtendedAudioDecoderSession
}

public extension ExtendedAudioDecoderFactory {
    func canOpen(url: URL, detectedFormat: ExtendedAudioFormat) -> Bool {
        supportedFormats.contains(detectedFormat)
    }
}

/// Thread-safe registry mapping extended audio files (OGG / Opus / APE / WV)
/// to registered `ExtendedAudioDecoderFactory` implementations.
public final class ExtendedAudioDecoderRegistry: @unchecked Sendable {
    /// Process-wide default registry preloaded with the native CoreAudio Ogg/Opus decoder.
    public static let shared = ExtendedAudioDecoderRegistry(factories: [
        OggOpusDecoderFactory(),
    ])

    private let lock = NSLock()
    private var factories: [any ExtendedAudioDecoderFactory]

    /// Creates a registry initialized with `factories` (checked in order).
    public init(factories: [any ExtendedAudioDecoderFactory] = [OggOpusDecoderFactory()]) {
        self.factories = factories
    }

    /// Registers `factory` with highest priority so custom codec backends override defaults.
    public func register(_ factory: any ExtendedAudioDecoderFactory) {
        lock.lock()
        factories.insert(factory, at: 0)
        lock.unlock()
    }

    /// Detects an extended format using container magic bytes first, then file extension.
    public func detectFormat(at url: URL) -> ExtendedAudioFormat? {
        if let info = ExtendedContainerSniffer.inspect(url: url) {
            return info.format
        }
        return ExtendedAudioFormat(fileExtension: url.pathExtension)
    }

    /// Returns `true` when `url` should be routed through an extended decoder.
    public func shouldHandle(url: URL) -> Bool {
        detectFormat(at: url) != nil
    }

    /// Opens a decoding session for `url`, or throws a descriptive `AudioEngineError.loadFailed`.
    public func openSession(url: URL) throws -> any ExtendedAudioDecoderSession {
        let inspectedInfo = ExtendedContainerSniffer.inspect(url: url)
        guard let format = inspectedInfo?.format ?? ExtendedAudioFormat(fileExtension: url.pathExtension) else {
            throw AudioEngineError.loadFailed(
                description: "Unrecognized extended audio format for \(url.lastPathComponent)"
            )
        }

        let snapshot = lock.withLock { factories }
        for factory in snapshot where factory.canOpen(url: url, detectedFormat: format) {
            return try factory.open(url: url)
        }

        if let info = inspectedInfo {
            let detail = "\(info.format.rawValue) (\(Int(info.sampleRate)) Hz, \(info.channelCount) ch)"
            throw AudioEngineError.loadFailed(
                description: "No PCM decoder backend registered for \(detail)"
            )
        }
        throw AudioEngineError.loadFailed(
            description: "No PCM decoder backend registered for \(format.rawValue)"
        )
    }
}
