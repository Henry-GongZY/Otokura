import Foundation

/// Technical quality descriptor extracted from an audio file.
///
/// A value object attached to `Track`; fields are optional because extraction
/// may fail for some containers.
public struct AudioQualityInfo: Codable, Hashable, Sendable {
    /// Detected container/codec format.
    public var format: AudioFormat
    /// Sample rate in Hz (e.g. 44100).
    public var sampleRateHz: Int?
    /// Bit depth for lossless formats (e.g. 16, 24).
    public var bitDepth: Int?
    /// Average bitrate in kbit/s.
    public var bitrateKbps: Int?
    /// Number of audio channels.
    public var channelCount: Int?

    public init(
        format: AudioFormat,
        sampleRateHz: Int? = nil,
        bitDepth: Int? = nil,
        bitrateKbps: Int? = nil,
        channelCount: Int? = nil
    ) {
        self.format = format
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.bitrateKbps = bitrateKbps
        self.channelCount = channelCount
    }

    /// Convenience flag derived from the detected format.
    public var isLossless: Bool { format.isLossless }
}
