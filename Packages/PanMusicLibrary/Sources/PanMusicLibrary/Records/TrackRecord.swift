import Foundation
import GRDB
import PanMusicCore

/// SQLite row of the `tracks` table; flattens `Track` and `AudioQualityInfo`.
struct TrackRecord: Codable, FetchableRecord, PersistableRecord {
    static let databaseTableName = "tracks"
    static func databaseDateEncodingStrategy(for column: String) -> DatabaseDateEncodingStrategy {
        .timeIntervalSince1970
    }
    static func databaseDateDecodingStrategy(for column: String) -> DatabaseDateDecodingStrategy {
        .timeIntervalSince1970
    }
    static func databaseUUIDEncodingStrategy(for column: String) -> DatabaseUUIDEncodingStrategy {
        .uppercaseString
    }

    var id: UUID
    var title: String
    var artist: String?
    var albumArtist: String?
    var album: String?
    var genre: String?
    var trackNumber: Int?
    var discNumber: Int?
    var year: Int?
    var durationSeconds: Double?
    var qualityFormat: String?
    var qualitySampleRateHz: Int?
    var qualityBitDepth: Int?
    var qualityBitrateKbps: Int?
    var qualityChannelCount: Int?
    var fileName: String
    var filePath: String?
    var fileSizeBytes: Int64?
    var cloudAccountID: UUID?
    var cloudPath: String?
    var artworkHash: String?
    var lrcFilePath: String?
    var isFavorite: Bool
    var playCount: Int
    var resumePositionSeconds: Double?
    var addedAt: Date
    var lastPlayedAt: Date?

    init(model: Track) {
        id = model.id
        title = model.title
        artist = model.artist
        albumArtist = model.albumArtist
        album = model.album
        genre = model.genre
        trackNumber = model.trackNumber
        discNumber = model.discNumber
        year = model.year
        durationSeconds = model.durationSeconds
        qualityFormat = model.quality?.format.rawValue
        qualitySampleRateHz = model.quality?.sampleRateHz
        qualityBitDepth = model.quality?.bitDepth
        qualityBitrateKbps = model.quality?.bitrateKbps
        qualityChannelCount = model.quality?.channelCount
        fileName = model.fileName
        filePath = model.filePath
        fileSizeBytes = model.fileSizeBytes
        cloudAccountID = model.cloudAccountID
        cloudPath = model.cloudPath
        artworkHash = model.artworkHash
        lrcFilePath = model.lrcFilePath
        isFavorite = model.isFavorite
        playCount = model.playCount
        resumePositionSeconds = model.resumePositionSeconds
        addedAt = model.addedAt
        lastPlayedAt = model.lastPlayedAt
    }

    var model: Track {
        let quality: AudioQualityInfo?
        if let formatRaw = qualityFormat {
            quality = AudioQualityInfo(
                format: AudioFormat(rawValue: formatRaw) ?? .unknown,
                sampleRateHz: qualitySampleRateHz,
                bitDepth: qualityBitDepth,
                bitrateKbps: qualityBitrateKbps,
                channelCount: qualityChannelCount)
        } else {
            quality = nil
        }
        return Track(
            id: id,
            title: title,
            artist: artist,
            albumArtist: albumArtist,
            album: album,
            genre: genre,
            trackNumber: trackNumber,
            discNumber: discNumber,
            year: year,
            durationSeconds: durationSeconds,
            quality: quality,
            fileName: fileName,
            filePath: filePath,
            fileSizeBytes: fileSizeBytes,
            cloudAccountID: cloudAccountID,
            cloudPath: cloudPath,
            artworkHash: artworkHash,
            lrcFilePath: lrcFilePath,
            isFavorite: isFavorite,
            playCount: playCount,
            resumePositionSeconds: resumePositionSeconds,
            addedAt: addedAt,
            lastPlayedAt: lastPlayedAt
        )
    }
}
