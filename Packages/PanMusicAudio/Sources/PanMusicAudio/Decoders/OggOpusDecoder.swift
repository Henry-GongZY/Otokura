import AudioToolbox
import AVFAudio
import Foundation
import PanMusicCore

/// Factory opening `OggOpusDecoderSession` for Ogg-encapsulated Opus streams.
public struct OggOpusDecoderFactory: ExtendedAudioDecoderFactory {
    public let supportedFormats: Set<ExtendedAudioFormat> = [.opus]

    public init() {}

    public func open(url: URL) throws -> any ExtendedAudioDecoderSession {
        try OggOpusDecoderSession(url: url)
    }
}

/// Decodes an Ogg/Opus bitstream (`.opus` / `.ogg` with `OpusHead`) into
/// standard 48 kHz Float32 `AVAudioPCMBuffer` chunks using CoreAudio's native
/// `kAudioFormatOpus` `AVAudioConverter`.
public final class OggOpusDecoderSession: ExtendedAudioDecoderSession {
    public let info: DecodedAudioStreamInfo
    public let processingFormat: AVAudioFormat
    public private(set) var currentFrame: AVAudioFramePosition = 0

    private let head: OpusHeadHeader
    private let audioPackets: [IndexedOpusPacket]
    private let inputFormat: AVAudioFormat
    private let converter: AVAudioConverter

    private var packetIndex = 0
    private var didFlushConverter = false
    private var framesToDiscard: AVAudioFramePosition
    private var leftoverFrames: [[Float]] = []
    private var leftoverOffset = 0

    /// Opens and indexes an Ogg/Opus file from `url`.
    public convenience init(url: URL) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw AudioEngineError.loadFailed(description: "Cannot read Opus file: \(error)")
        }
        try self.init(data: data)
    }

    /// Opens and indexes an in-memory Ogg/Opus bitstream.
    public init(data: Data) throws {
        let pages = OggContainerParser.parsePages(from: data)
        let packets = OggContainerParser.extractPackets(from: pages)
        guard let first = packets.first,
              let head = OggContainerParser.parseOpusHead(first.data) else {
            throw AudioEngineError.loadFailed(description: "Missing or invalid OpusHead header")
        }
        let channels = AVAudioChannelCount(head.channelCount)
        guard channels >= 1, channels <= 2 else {
            throw AudioEngineError.loadFailed(
                description: "Unsupported Opus channel count: \(head.channelCount)"
            )
        }
        let bundle = try Self.makeConverter(channels: channels)
        let indexed = Self.indexAudioPackets(from: packets)
        let runningFrame = indexed.last.map { $0.startGranuleFrame + $0.frameCount } ?? 0
        let lastGranule = pages.reversed().first(where: { $0.granulePosition > 0 })?.granulePosition
        let rawTotal = lastGranule.map { AVAudioFramePosition($0) } ?? runningFrame
        let totalOutputFrames = max(0, rawTotal - AVAudioFramePosition(head.preSkip))
        guard totalOutputFrames > 0 else {
            throw AudioEngineError.loadFailed(description: "Opus stream contains zero audio frames")
        }

        self.head = head
        self.audioPackets = indexed
        self.inputFormat = bundle.compressedFormat
        self.processingFormat = bundle.pcmFormat
        self.converter = bundle.converter
        self.framesToDiscard = AVAudioFramePosition(head.preSkip)
        self.info = DecodedAudioStreamInfo(
            format: .opus,
            sampleRate: 48_000,
            channelCount: channels,
            bitDepth: nil,
            totalFrames: totalOutputFrames
        )
    }

    private struct ConverterBundle {
        let compressedFormat: AVAudioFormat
        let pcmFormat: AVAudioFormat
        let converter: AVAudioConverter
    }

    private static func makeConverter(channels: AVAudioChannelCount) throws -> ConverterBundle {
        guard let pcmFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: channels) else {
            throw AudioEngineError.loadFailed(description: "Cannot construct 48 kHz PCM format")
        }
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48_000, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
            mChannelsPerFrame: channels, mBitsPerChannel: 0, mReserved: 0
        )
        guard let compressedFormat = AVAudioFormat(streamDescription: &asbd),
              let converter = AVAudioConverter(from: compressedFormat, to: pcmFormat) else {
            throw AudioEngineError.loadFailed(description: "CoreAudio Opus decoder unavailable")
        }
        converter.primeMethod = .none
        return ConverterBundle(compressedFormat: compressedFormat, pcmFormat: pcmFormat, converter: converter)
    }

    private static func indexAudioPackets(from packets: [OggPacket]) -> [IndexedOpusPacket] {
        var audioStart = 1
        if packets.count > 1, packets[1].data.starts(with: Data("OpusTags".utf8)) {
            audioStart = 2
        }
        var indexed: [IndexedOpusPacket] = []
        var runningFrame: AVAudioFramePosition = 0
        for packet in packets.dropFirst(audioStart) where !packet.data.isEmpty {
            let durationFrames = packetFrameCount(packet.data)
            indexed.append(IndexedOpusPacket(
                data: packet.data,
                startGranuleFrame: runningFrame,
                frameCount: durationFrames
            ))
            runningFrame += durationFrames
        }
        return indexed
    }

    public func seek(toFrame frame: AVAudioFramePosition) throws {
        let clamped = min(max(frame, 0), info.totalFrames)
        let targetRawFrame = clamped + AVAudioFramePosition(head.preSkip)

        converter.reset()
        leftoverFrames = []
        leftoverOffset = 0
        didFlushConverter = false
        currentFrame = clamped

        guard clamped < info.totalFrames else {
            packetIndex = audioPackets.count
            framesToDiscard = 0
            return
        }

        // Find packet containing targetRawFrame and step back 1 packet for Opus preroll.
        let matchIndex = audioPackets.lastIndex { $0.startGranuleFrame <= targetRawFrame } ?? 0
        let startIndex = max(0, matchIndex - 1)
        let startRawFrame = audioPackets.indices.contains(startIndex)
            ? audioPackets[startIndex].startGranuleFrame
            : 0
        packetIndex = startIndex
        framesToDiscard = max(0, targetRawFrame - startRawFrame)
    }

    public func readNextBuffer(frameCapacity: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard frameCapacity > 0, currentFrame < info.totalFrames else { return nil }
        let remainingTotal = info.totalFrames - currentFrame
        let targetFrames = Int(min(AVAudioFramePosition(frameCapacity), remainingTotal))
        guard targetFrames > 0,
              let output = AVAudioPCMBuffer(
                  pcmFormat: processingFormat,
                  frameCapacity: AVAudioFrameCount(targetFrames)
              ),
              let dstChannels = output.floatChannelData else {
            return nil
        }

        let channelCount = Int(processingFormat.channelCount)
        var written = 0

        while written < targetFrames {
            if leftoverOffset < (leftoverFrames.first?.count ?? 0) {
                written += drainLeftover(into: dstChannels, dstOffset: written, maxFrames: targetFrames - written)
                continue
            }
            if packetIndex < audioPackets.count {
                let packet = audioPackets[packetIndex]
                packetIndex += 1
                let decoded = try decodePacket(packet)
                let primingConsumed = max(0, packet.frameCount - AVAudioFramePosition(decoded.frameLength))
                if primingConsumed > 0, framesToDiscard > 0 {
                    framesToDiscard = max(0, framesToDiscard - primingConsumed)
                }
                written += appendDecoded(
                    decoded,
                    into: dstChannels,
                    dstOffset: written,
                    remainingCapacity: targetFrames - written,
                    channelCount: channelCount
                )
            } else if !didFlushConverter {
                didFlushConverter = true
                let flushed = try flushConverter()
                written += appendDecoded(
                    flushed,
                    into: dstChannels,
                    dstOffset: written,
                    remainingCapacity: targetFrames - written,
                    channelCount: channelCount
                )
            } else {
                break
            }
        }

        guard written > 0 else { return nil }
        output.frameLength = AVAudioFrameCount(written)
        currentFrame += AVAudioFramePosition(written)
        return output
    }

    private func appendDecoded(
        _ decoded: AVAudioPCMBuffer,
        into dstChannels: UnsafePointer<UnsafeMutablePointer<Float>>,
        dstOffset: Int,
        remainingCapacity: Int,
        channelCount: Int
    ) -> Int {
        guard decoded.frameLength > 0, let srcChannels = decoded.floatChannelData else { return 0 }
        let decodedCount = Int(decoded.frameLength)
        let drop = Int(min(framesToDiscard, AVAudioFramePosition(decodedCount)))
        framesToDiscard -= AVAudioFramePosition(drop)
        let available = decodedCount - drop
        guard available > 0 else { return 0 }

        let copyCount = min(available, remainingCapacity)
        for chIndex in 0..<channelCount {
            dstChannels[chIndex].advanced(by: dstOffset)
                .update(from: srcChannels[chIndex].advanced(by: drop), count: copyCount)
        }
        if copyCount < available {
            let tailStart = drop + copyCount
            let tailCount = available - copyCount
            leftoverFrames = (0..<channelCount).map { chIndex in
                Array(UnsafeBufferPointer(start: srcChannels[chIndex].advanced(by: tailStart), count: tailCount))
            }
            leftoverOffset = 0
        }
        return copyCount
    }

    // MARK: - Packet decoding & RFC 6716 framing

    private func drainLeftover(
        into dstChannels: UnsafePointer<UnsafeMutablePointer<Float>>,
        dstOffset: Int,
        maxFrames: Int
    ) -> Int {
        guard let firstChannel = leftoverFrames.first else { return 0 }
        let available = firstChannel.count - leftoverOffset
        let count = min(available, maxFrames)
        for chIndex in 0..<leftoverFrames.count {
            leftoverFrames[chIndex].withUnsafeBufferPointer { src in
                guard let base = src.baseAddress else { return }
                dstChannels[chIndex].advanced(by: dstOffset)
                    .update(from: base.advanced(by: leftoverOffset), count: count)
            }
        }
        leftoverOffset += count
        if leftoverOffset >= firstChannel.count {
            leftoverFrames = []
            leftoverOffset = 0
        }
        return count
    }

    private func decodePacket(_ packet: IndexedOpusPacket) throws -> AVAudioPCMBuffer {
        let compressed = AVAudioCompressedBuffer(
            format: inputFormat,
            packetCapacity: 1,
            maximumPacketSize: max(packet.data.count, 1)
        )
        compressed.packetCount = 1
        compressed.byteLength = UInt32(packet.data.count)
        packet.data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            compressed.data.copyMemory(from: base, byteCount: packet.data.count)
        }
        if let desc = compressed.packetDescriptions {
            desc[0] = AudioStreamPacketDescription(
                mStartOffset: 0,
                mVariableFramesInPacket: UInt32(packet.frameCount),
                mDataByteSize: UInt32(packet.data.count)
            )
        }

        let capacity = AVAudioFrameCount(max(packet.frameCount, 2880))
        guard let pcm = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: capacity) else {
            throw AudioEngineError.loadFailed(description: "Unable to allocate Opus PCM buffer")
        }

        var supplied = false
        var conversionError: NSError?
        converter.convert(to: pcm, error: &conversionError) { _, outStatus in
            if supplied {
                outStatus.pointee = .noDataNow
                return nil
            }
            supplied = true
            outStatus.pointee = .haveData
            return compressed
        }
        if let conversionError {
            throw AudioEngineError.loadFailed(
                description: "Opus packet decode failed: \(conversionError.localizedDescription)"
            )
        }
        return pcm
    }

    private func flushConverter() throws -> AVAudioPCMBuffer {
        guard let pcm = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: 2_880) else {
            throw AudioEngineError.loadFailed(description: "Unable to allocate Opus flush buffer")
        }
        var conversionError: NSError?
        converter.convert(to: pcm, error: &conversionError) { _, outStatus in
            outStatus.pointee = .endOfStream
            return nil
        }
        return pcm
    }

    /// Computes exact 48 kHz sample count of an RFC 6716 Opus packet from its TOC byte.
    static func packetFrameCount(_ packet: Data) -> AVAudioFramePosition {
        guard let toc = packet.first else { return 960 }
        let config = Int(toc >> 3)
        let samplesPerFrame: AVAudioFramePosition
        if config < 12 {
            let silkSizes: [AVAudioFramePosition] = [480, 960, 1920, 2880]
            samplesPerFrame = silkSizes[config % 4]
        } else if config < 16 {
            let hybridSizes: [AVAudioFramePosition] = [480, 960]
            samplesPerFrame = hybridSizes[config % 2]
        } else {
            let celtSizes: [AVAudioFramePosition] = [120, 240, 480, 960]
            samplesPerFrame = celtSizes[config % 4]
        }

        let frameCountCode = toc & 0x03
        let framesInPacket: AVAudioFramePosition
        switch frameCountCode {
        case 0:
            framesInPacket = 1
        case 1, 2:
            framesInPacket = 2
        default:
            framesInPacket = packet.count > 1 ? AVAudioFramePosition(packet[1] & 0x3F) : 1
        }
        return max(samplesPerFrame * max(framesInPacket, 1), 120)
    }
}

private struct IndexedOpusPacket: Sendable {
    let data: Data
    let startGranuleFrame: AVAudioFramePosition
    let frameCount: AVAudioFramePosition
}
