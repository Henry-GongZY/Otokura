import Foundation

/// Canonical list of audio formats PanMusic recognizes by file extension.
public enum AudioFormat: String, Codable, CaseIterable, Hashable, Sendable {
    case mp3
    case aac
    case m4a
    case flac
    case alac
    case wav
    case aiff
    case ogg
    case opus
    case ape
    /// WavPack container, whose conventional file extension is `.wv`.
    case wavPack = "wv"
    case unknown

    /// Whether the format typically carries lossless (PCM-equivalent) content.
    public var isLossless: Bool {
        switch self {
        case .flac, .alac, .wav, .aiff, .ape, .wavPack:
            return true
        case .mp3, .aac, .m4a, .ogg, .opus, .unknown:
            return false
        }
    }

    /// Maps a file extension (case-insensitive) to a format, falling back to `.unknown`.
    public init(fileExtension: String) {
        self = AudioFormat(rawValue: fileExtension.lowercased()) ?? .unknown
    }
}
