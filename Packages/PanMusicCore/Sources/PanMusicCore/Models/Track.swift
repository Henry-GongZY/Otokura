import Foundation

/// A single audio track in the library, backed by either a local file or a
/// remote cloud item (exactly one of `filePath` / `cloudPath` is expected).
public struct Track: Identifiable, Codable, Hashable, Sendable {
    /// Unique library identifier.
    public var id: UUID
    /// Display title, normally extracted from metadata tags or the file name.
    public var title: String
    public var artist: String?
    /// Album artist tag, used to group multi-artist albums.
    public var albumArtist: String?
    public var album: String?
    public var genre: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    /// Duration in seconds; `nil` until metadata extraction succeeds.
    public var durationSeconds: Double?
    /// Technical quality descriptor extracted from the file.
    public var quality: AudioQualityInfo?
    /// File name including extension.
    public var fileName: String
    /// Absolute local file path when the track is imported or fully downloaded.
    public var filePath: String?
    public var fileSizeBytes: Int64?
    /// Owning cloud account when the track lives on a mounted remote source.
    public var cloudAccountID: UUID?
    /// Remote path within the owning cloud account, rooted at the mount point.
    public var cloudPath: String?
    /// SHA256 hash key into the shared artwork cache; `nil` when no artwork.
    public var artworkHash: String?
    /// Local path of a sidecar `.lrc` lyrics file, when present.
    public var lrcFilePath: String?
    public var isFavorite: Bool
    public var playCount: Int
    /// Audiobook/podcast resume position in seconds.
    public var resumePositionSeconds: Double?
    public var addedAt: Date
    public var lastPlayedAt: Date?

    /// Creates a track with sensible defaults for library ingestion.
    public init(
        id: UUID = UUID(),
        title: String,
        artist: String? = nil,
        albumArtist: String? = nil,
        album: String? = nil,
        genre: String? = nil,
        trackNumber: Int? = nil,
        discNumber: Int? = nil,
        year: Int? = nil,
        durationSeconds: Double? = nil,
        quality: AudioQualityInfo? = nil,
        fileName: String,
        filePath: String? = nil,
        fileSizeBytes: Int64? = nil,
        cloudAccountID: UUID? = nil,
        cloudPath: String? = nil,
        artworkHash: String? = nil,
        lrcFilePath: String? = nil,
        isFavorite: Bool = false,
        playCount: Int = 0,
        resumePositionSeconds: Double? = nil,
        addedAt: Date = Date(),
        lastPlayedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.albumArtist = albumArtist
        self.album = album
        self.genre = genre
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.year = year
        self.durationSeconds = durationSeconds
        self.quality = quality
        self.fileName = fileName
        self.filePath = filePath
        self.fileSizeBytes = fileSizeBytes
        self.cloudAccountID = cloudAccountID
        self.cloudPath = cloudPath
        self.artworkHash = artworkHash
        self.lrcFilePath = lrcFilePath
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.resumePositionSeconds = resumePositionSeconds
        self.addedAt = addedAt
        self.lastPlayedAt = lastPlayedAt
    }
}
