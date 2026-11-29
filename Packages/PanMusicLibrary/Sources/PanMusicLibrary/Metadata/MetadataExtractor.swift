import AVFoundation
import Foundation
import PanMusicCore

/// Errors raised while extracting metadata from audio files.
public enum MetadataExtractorError: Error, Hashable, Sendable {
    case unreadableFile(path: String)
}

/// Tag, duration, artwork and quality fields extracted from one audio file.
public struct ExtractedMetadata: Equatable, Sendable {
    public var title: String
    public var artist: String?
    public var albumArtist: String?
    public var album: String?
    public var genre: String?
    public var trackNumber: Int?
    public var discNumber: Int?
    public var year: Int?
    public var durationSeconds: Double
    public var artworkData: Data?
    public var quality: AudioQualityInfo
}

/// Intermediate tag bundle produced while scanning common metadata items.
private struct ExtractedTags {
    var title: String
    var artist: String?
    var albumArtist: String?
    var album: String?
    var genre: String?
    var trackNumber: Int?
    var discNumber: Int?
    var year: Int?
    var artworkData: Data?
}

/// Extracts metadata from local audio files via `AVURLAsset` and `AVAudioFile`.
public struct MetadataExtractor: Sendable {
    public init() {}

    /// Extracts tags, duration, artwork and quality information from `url`.
    /// Titles fall back to the file name when no tag is present.
    public func extract(from url: URL) async throws -> ExtractedMetadata {
        let asset = AVURLAsset(url: url)
        let durationTime: CMTime
        do {
            durationTime = try await asset.load(.duration)
        } catch {
            throw MetadataExtractorError.unreadableFile(path: url.path)
        }
        let durationSeconds = CMTimeGetSeconds(durationTime)
        guard durationTime.isNumeric, durationSeconds.isFinite, durationSeconds > 0 else {
            throw MetadataExtractorError.unreadableFile(path: url.path)
        }

        let items = try await asset.load(.commonMetadata)
        let tags = await extractTags(from: items, fallbackTitle: url.deletingPathExtension().lastPathComponent)
        let quality = extractQuality(from: url, durationSeconds: durationSeconds)

        return ExtractedMetadata(
            title: tags.title,
            artist: tags.artist,
            albumArtist: tags.albumArtist,
            album: tags.album,
            genre: tags.genre,
            trackNumber: tags.trackNumber,
            discNumber: tags.discNumber,
            year: tags.year,
            durationSeconds: durationSeconds,
            artworkData: tags.artworkData,
            quality: quality)
    }

    // MARK: - Tags

    private func extractTags(from items: [AVMetadataItem], fallbackTitle: String) async -> ExtractedTags {
        let title = await strings(
            identifiers: [.commonIdentifierTitle, .id3MetadataTitleDescription], items: items).first
            ?? fallbackTitle
        let artist = await strings(
            identifiers: [.commonIdentifierArtist, .id3MetadataLeadPerformer], items: items).first
        let albumArtist = await strings(
            identifiers: [.iTunesMetadataAlbumArtist, .id3MetadataBand], items: items).first
        let album = await strings(
            identifiers: [.commonIdentifierAlbumName, .id3MetadataAlbumTitle], items: items).first
        let genre = await strings(
            identifiers: [.iTunesMetadataUserGenre, .id3MetadataContentType], items: items).first
        let trackNumber = await numbers(
            identifiers: [.iTunesMetadataTrackNumber, .id3MetadataTrackNumber], items: items).first
        let discNumber = await numbers(
            identifiers: [.iTunesMetadataDiscNumber, .id3MetadataPartOfASet], items: items).first
        let year = await yearValue(items: items)
        let artworkData = await artworkValue(items: items)
        return ExtractedTags(
            title: title,
            artist: artist,
            albumArtist: albumArtist,
            album: album,
            genre: genre,
            trackNumber: trackNumber,
            discNumber: discNumber,
            year: year,
            artworkData: artworkData)
    }

    private func strings(identifiers: [AVMetadataIdentifier], items: [AVMetadataItem]) async -> [String] {
        var values: [String] = []
        for identifier in identifiers {
            let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier)
            for match in matches {
                if let value = try? await match.load(.stringValue), !value.isEmpty {
                    values.append(value)
                }
            }
        }
        return values
    }

    private func numbers(identifiers: [AVMetadataIdentifier], items: [AVMetadataItem]) async -> [Int] {
        var values: [Int] = []
        for identifier in identifiers {
            let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier)
            for match in matches {
                if let number = try? await match.load(.numberValue) {
                    values.append(number.intValue)
                    continue
                }
                if let raw = try? await match.load(.stringValue) {
                    // Handles "3/12" style slash-joined values.
                    let prefix = raw.split(separator: "/").first.map(String.init) ?? raw
                    if let parsed = Int(prefix.trimmingCharacters(in: .whitespaces)) {
                        values.append(parsed)
                    }
                }
            }
        }
        return values
    }

    private func yearValue(items: [AVMetadataItem]) async -> Int? {
        let dates = await strings(identifiers: [.commonIdentifierCreationDate, .id3MetadataYear], items: items)
        for date in dates {
            let digits = date.prefix(4)
            if digits.count == 4, let year = Int(digits) {
                return year
            }
        }
        return nil
    }

    private func artworkValue(items: [AVMetadataItem]) async -> Data? {
        let matches = AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork)
        for match in matches {
            if let data = try? await match.load(.dataValue), !data.isEmpty {
                return data
            }
        }
        return nil
    }

    // MARK: - Quality

    private func extractQuality(from url: URL, durationSeconds: Double) -> AudioQualityInfo {
        var sampleRateHz: Int?
        var channelCount: Int?
        var bitDepth: Int?

        if let file = try? AVAudioFile(forReading: url) {
            let format = file.processingFormat
            sampleRateHz = Int(format.sampleRate)
            channelCount = Int(format.channelCount)
            if let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format.formatDescription)?.pointee,
               asbd.mBitsPerChannel > 0 {
                bitDepth = Int(asbd.mBitsPerChannel)
            }
        }

        var bitrateKbps: Int?
        if let size = fileSizeBytes(at: url), size > 0 {
            bitrateKbps = Int((Double(size) * 8 / durationSeconds / 1000).rounded())
        }

        return AudioQualityInfo(
            format: AudioFormat(fileExtension: url.pathExtension),
            sampleRateHz: sampleRateHz,
            bitDepth: bitDepth,
            bitrateKbps: bitrateKbps,
            channelCount: channelCount)
    }

    private func fileSizeBytes(at url: URL) -> Int64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attributes[.size] as? Int64
    }
}
