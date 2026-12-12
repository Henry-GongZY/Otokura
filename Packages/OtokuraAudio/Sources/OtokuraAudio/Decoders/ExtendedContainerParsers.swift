import AVFAudio
import Foundation

/// One parsed RFC 3533 Ogg page.
struct OggPage: Sendable {
    let headerType: UInt8
    let granulePosition: Int64
    let serialNumber: UInt32
    let sequenceNumber: UInt32
    let segmentLengths: [UInt8]
    let payload: Data

    var isContinuedPacket: Bool { (headerType & 0x01) != 0 }
    var isBeginningOfStream: Bool { (headerType & 0x02) != 0 }
    var isEndOfStream: Bool { (headerType & 0x04) != 0 }
}

/// One reassembled logical packet inside an Ogg bitstream.
struct OggPacket: Sendable {
    let data: Data
    /// Granule position of the Ogg page on which this packet terminated (`-1` if unspecified).
    let granulePosition: Int64
}

/// Parsed RFC 7845 `OpusHead` identification header.
struct OpusHeadHeader: Equatable, Sendable {
    let version: UInt8
    let channelCount: UInt8
    let preSkip: UInt16
    let inputSampleRate: UInt32
    let outputGain: Int16
    let mappingFamily: UInt8
}

/// Pure Swift RFC 3533 Ogg page and packet demuxer.
enum OggContainerParser {
    private static let oggMagic = Data("OggS".utf8)
    private static let opusHeadMagic = Data("OpusHead".utf8)
    private static let vorbisHeadMagic = Data([0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73])

    /// Reads all valid Ogg pages sequentially from `data`.
    static func parsePages(from data: Data) -> [OggPage] {
        var pages: [OggPage] = []
        var offset = 0
        while offset + 27 <= data.count {
            guard data.subdata(in: offset..<(offset + 4)) == oggMagic else {
                break
            }
            let version = data[offset + 4]
            guard version == 0 else { break }

            let headerType = data[offset + 5]
            let granule = readInt64LE(data, at: offset + 6)
            let serial = readUInt32LE(data, at: offset + 14)
            let sequence = readUInt32LE(data, at: offset + 18)
            let pageSegments = Int(data[offset + 26])

            let tableStart = offset + 27
            let tableEnd = tableStart + pageSegments
            guard tableEnd <= data.count else { break }

            let segmentLengths = Array(data[tableStart..<tableEnd])
            let payloadLength = segmentLengths.reduce(0) { $0 + Int($1) }
            let payloadEnd = tableEnd + payloadLength
            guard payloadEnd <= data.count else { break }

            let payload = data.subdata(in: tableEnd..<payloadEnd)
            pages.append(OggPage(
                headerType: headerType,
                granulePosition: granule,
                serialNumber: serial,
                sequenceNumber: sequence,
                segmentLengths: segmentLengths,
                payload: payload
            ))
            offset = payloadEnd
        }
        return pages
    }

    /// Reassembles complete logical packets spanning segment tables and page boundaries.
    static func extractPackets(from pages: [OggPage]) -> [OggPacket] {
        var packets: [OggPacket] = []
        var currentPacket = Data()

        for page in pages {
            var payloadCursor = 0
            for (idx, segLen) in page.segmentLengths.enumerated() {
                let length = Int(segLen)
                let sliceEnd = payloadCursor + length
                guard sliceEnd <= page.payload.count else { break }
                currentPacket.append(page.payload.subdata(in: payloadCursor..<sliceEnd))
                payloadCursor = sliceEnd

                if segLen < 255 {
                    let isLastSegment = idx == page.segmentLengths.count - 1
                    let granule = isLastSegment ? page.granulePosition : -1
                    packets.append(OggPacket(data: currentPacket, granulePosition: granule))
                    currentPacket = Data()
                }
            }
        }
        return packets
    }

    /// Parses an RFC 7845 `OpusHead` packet.
    static func parseOpusHead(_ packetData: Data) -> OpusHeadHeader? {
        guard packetData.count >= 19,
              packetData.subdata(in: 0..<8) == opusHeadMagic else {
            return nil
        }
        let version = packetData[8]
        let channels = packetData[9]
        guard channels >= 1 else { return nil }
        let preSkip = readUInt16LE(packetData, at: 10)
        let inputRate = readUInt32LE(packetData, at: 12)
        let gain = Int16(bitPattern: readUInt16LE(packetData, at: 16))
        let mapping = packetData[18]
        return OpusHeadHeader(
            version: version,
            channelCount: channels,
            preSkip: preSkip,
            inputSampleRate: inputRate,
            outputGain: gain,
            mappingFamily: mapping
        )
    }

    /// Inspects an Ogg bitstream (`OpusHead` or `\x01vorbis`) and extracts stream metadata.
    static func inspectStream(from data: Data) -> DecodedAudioStreamInfo? {
        let pages = parsePages(from: data)
        guard !pages.isEmpty else { return nil }
        let packets = extractPackets(from: pages)
        guard let firstPacket = packets.first?.data else { return nil }

        let lastGranule = pages.reversed().first(where: { $0.granulePosition > 0 })?.granulePosition ?? 0

        if let opus = parseOpusHead(firstPacket) {
            let totalFrames = max(0, lastGranule - Int64(opus.preSkip))
            return DecodedAudioStreamInfo(
                format: .opus,
                sampleRate: 48_000,
                channelCount: AVAudioChannelCount(opus.channelCount),
                bitDepth: nil,
                totalFrames: AVAudioFramePosition(totalFrames)
            )
        }

        if firstPacket.count >= 30, firstPacket.subdata(in: 0..<7) == vorbisHeadMagic {
            let channels = AVAudioChannelCount(firstPacket[11])
            let sampleRate = Double(readUInt32LE(firstPacket, at: 12))
            guard channels > 0, sampleRate > 0 else { return nil }
            return DecodedAudioStreamInfo(
                format: .oggVorbis,
                sampleRate: sampleRate,
                channelCount: channels,
                bitDepth: nil,
                totalFrames: AVAudioFramePosition(max(0, lastGranule))
            )
        }
        return nil
    }
}

/// Parses Monkey's Audio (`.ape`, `MAC `) binary headers (v3.98+ descriptor and legacy <= v3.97).
enum APEHeaderParser {
    private static let magic = Data("MAC ".utf8)

    static func inspect(data: Data) -> DecodedAudioStreamInfo? {
        guard data.count >= 32, data.subdata(in: 0..<4) == magic else { return nil }
        let version = readUInt16LE(data, at: 4)
        if version >= 3980 {
            return inspectModernHeader(data: data)
        }
        return inspectLegacyHeader(data: data)
    }

    private static func inspectModernHeader(data: Data) -> DecodedAudioStreamInfo? {
        guard data.count >= 52 else { return nil }
        let descriptorBytes = Int(readUInt32LE(data, at: 8))
        let headerOffset = max(descriptorBytes, 52)
        guard data.count >= headerOffset + 24 else { return nil }

        let blocksPerFrame = Int64(readUInt32LE(data, at: headerOffset + 4))
        let finalFrameBlocks = Int64(readUInt32LE(data, at: headerOffset + 8))
        let totalFramesCount = Int64(readUInt32LE(data, at: headerOffset + 12))
        let bitsPerSample = Int(readUInt16LE(data, at: headerOffset + 16))
        let channels = AVAudioChannelCount(readUInt16LE(data, at: headerOffset + 18))
        let sampleRate = Double(readUInt32LE(data, at: headerOffset + 20))

        guard channels > 0, sampleRate > 0 else { return nil }
        let totalSamples: Int64 = totalFramesCount > 0
            ? (totalFramesCount - 1) * blocksPerFrame + finalFrameBlocks
            : 0
        return DecodedAudioStreamInfo(
            format: .ape,
            sampleRate: sampleRate,
            channelCount: channels,
            bitDepth: bitsPerSample > 0 ? bitsPerSample : nil,
            totalFrames: AVAudioFramePosition(max(0, totalSamples))
        )
    }

    private static func inspectLegacyHeader(data: Data) -> DecodedAudioStreamInfo? {
        let channels = AVAudioChannelCount(readUInt16LE(data, at: 10))
        let sampleRate = Double(readUInt32LE(data, at: 12))
        let totalFramesCount = Int64(readUInt32LE(data, at: 24))
        let finalFrameBlocks = Int64(readUInt32LE(data, at: 28))
        guard channels > 0, sampleRate > 0 else { return nil }
        let blocksPerFrame: Int64 = 73_728
        let totalSamples: Int64 = totalFramesCount > 0
            ? (totalFramesCount - 1) * blocksPerFrame + finalFrameBlocks
            : 0
        return DecodedAudioStreamInfo(
            format: .ape,
            sampleRate: sampleRate,
            channelCount: channels,
            bitDepth: 16,
            totalFrames: AVAudioFramePosition(max(0, totalSamples))
        )
    }
}

/// Parses WavPack (`.wv`, `wvpk`) block headers.
enum WavPackHeaderParser {
    private static let magic = Data("wvpk".utf8)
    private static let sampleRateTable: [Double] = [
        6_000, 8_000, 9_600, 11_025, 12_000, 16_000, 22_050, 24_000,
        32_000, 44_100, 48_000, 64_000, 88_200, 96_000, 192_000, 0,
    ]

    static func inspect(data: Data) -> DecodedAudioStreamInfo? {
        guard data.count >= 32, data.subdata(in: 0..<4) == magic else { return nil }
        let totalSamples = Int64(readUInt32LE(data, at: 12))
        let flags = readUInt32LE(data, at: 24)
        let bytesPerSample = Int((flags & 0x03) + 1)
        let isMono = (flags & 0x04) != 0
        let sampleRateIndex = Int((flags >> 23) & 0x0F)
        guard sampleRateIndex < sampleRateTable.count else { return nil }
        let sampleRate = sampleRateTable[sampleRateIndex]
        guard sampleRate > 0 else { return nil }

        return DecodedAudioStreamInfo(
            format: .wavPack,
            sampleRate: sampleRate,
            channelCount: isMono ? 1 : 2,
            bitDepth: bytesPerSample * 8,
            totalFrames: AVAudioFramePosition(max(0, totalSamples))
        )
    }
}

/// Sniffs extended container headers from local file bytes.
public enum ExtendedContainerSniffer {
    /// Inspects `url` (reading header and tail when needed for Ogg duration) and returns metadata.
    public static func inspect(url: URL) -> DecodedAudioStreamInfo? {
        guard url.isFileURL, let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            return nil
        }
        return inspect(data: data)
    }

    /// Inspects in-memory container bytes for Ogg/Opus, Ogg/Vorbis, APE, or WavPack.
    public static func inspect(data: Data) -> DecodedAudioStreamInfo? {
        if let ogg = OggContainerParser.inspectStream(from: data) {
            return ogg
        }
        if let ape = APEHeaderParser.inspect(data: data) {
            return ape
        }
        if let wavPack = WavPackHeaderParser.inspect(data: data) {
            return wavPack
        }
        return nil
    }
}

// MARK: - Little-endian binary helpers

private func readUInt16LE(_ data: Data, at offset: Int) -> UInt16 {
    UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
}

private func readUInt32LE(_ data: Data, at offset: Int) -> UInt32 {
    UInt32(data[offset])
        | (UInt32(data[offset + 1]) << 8)
        | (UInt32(data[offset + 2]) << 16)
        | (UInt32(data[offset + 3]) << 24)
}

private func readInt64LE(_ data: Data, at offset: Int) -> Int64 {
    var value: UInt64 = 0
    for byteIndex in 0..<8 {
        value |= UInt64(data[offset + byteIndex]) << (byteIndex * 8)
    }
    return Int64(bitPattern: value)
}
