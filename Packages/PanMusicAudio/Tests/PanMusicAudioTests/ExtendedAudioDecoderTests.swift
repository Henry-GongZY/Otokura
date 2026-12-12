import AudioToolbox
import AVFAudio
import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicAudio

final class ExtendedAudioDecoderTests: XCTestCase {
    // MARK: - Container Header Sniffing (OGG / Opus / APE / WV)

    func testContainerSnifferParsesOggVorbisAPEAndWavPackHeaders() throws {
        // 1. Ogg Vorbis identification header (\x01vorbis, 2ch, 44100 Hz, granule 88200 = 2.0s)
        var vorbisHead = Data([0x01, 0x76, 0x6F, 0x72, 0x62, 0x69, 0x73])
        appendUInt32LE(0, to: &vorbisHead) // vorbis_version
        vorbisHead.append(2)               // channels
        appendUInt32LE(44_100, to: &vorbisHead)
        vorbisHead.append(Data(repeating: 0, count: 14))
        let oggVorbis = makeOggPage(headerType: 0x02, granule: 0, sequence: 0, packets: [vorbisHead])
            + makeOggPage(headerType: 0x04, granule: 88_200, sequence: 1, packets: [Data([0xAA, 0xBB])])
        let vorbisInfo = try XCTUnwrap(ExtendedContainerSniffer.inspect(data: oggVorbis))
        XCTAssertEqual(vorbisInfo.format, .oggVorbis)
        XCTAssertEqual(vorbisInfo.sampleRate, 44_100)
        XCTAssertEqual(vorbisInfo.channelCount, 2)
        XCTAssertEqual(vorbisInfo.totalFrames, 88_200)
        XCTAssertEqual(vorbisInfo.durationSeconds, 2.0, accuracy: 0.001)

        // 2. Monkey's Audio (.ape) v3.99 descriptor + header (24-bit, 2ch, 44100 Hz, 132300 frames = 3.0s)
        let apeData = makeAPEHeader(sampleRate: 44_100, channels: 2, bitDepth: 24, totalSamples: 132_300)
        let apeInfo = try XCTUnwrap(ExtendedContainerSniffer.inspect(data: apeData))
        XCTAssertEqual(apeInfo.format, .ape)
        XCTAssertEqual(apeInfo.sampleRate, 44_100)
        XCTAssertEqual(apeInfo.channelCount, 2)
        XCTAssertEqual(apeInfo.bitDepth, 24)
        XCTAssertEqual(apeInfo.totalFrames, 132_300)
        XCTAssertEqual(apeInfo.durationSeconds, 3.0, accuracy: 0.001)

        // 3. WavPack (.wv) block header (96 kHz index 13, 24-bit = 3 bytes/sample, stereo, 192000 frames = 2.0s)
        let wvData = makeWavPackHeader(sampleRateIndex: 13, bytesPerSample: 3, isMono: false, totalSamples: 192_000)
        let wvInfo = try XCTUnwrap(ExtendedContainerSniffer.inspect(data: wvData))
        XCTAssertEqual(wvInfo.format, .wavPack)
        XCTAssertEqual(wvInfo.sampleRate, 96_000)
        XCTAssertEqual(wvInfo.channelCount, 2)
        XCTAssertEqual(wvInfo.bitDepth, 24)
        XCTAssertEqual(wvInfo.totalFrames, 192_000)
        XCTAssertEqual(wvInfo.durationSeconds, 2.0, accuracy: 0.001)
    }

    func testOpusTOCPacketFrameCounts() {
        // Config 1 (SILK 20ms = 960), code 0 (1 frame) -> 960
        XCTAssertEqual(OggOpusDecoderSession.packetFrameCount(Data([(1 << 3) | 0])), 960)
        // Config 16 (CELT 2.5ms = 120), code 0 (1 frame) -> 120
        XCTAssertEqual(OggOpusDecoderSession.packetFrameCount(Data([(16 << 3) | 0])), 120)
        // Config 19 (CELT 20ms = 960), code 1 (2 frames) -> 1920
        XCTAssertEqual(OggOpusDecoderSession.packetFrameCount(Data([(19 << 3) | 1])), 1920)
        // Config 19 (CELT 20ms = 960), code 3 (3 frames in byte 1) -> 2880
        XCTAssertEqual(OggOpusDecoderSession.packetFrameCount(Data([(19 << 3) | 3, 3])), 2880)
    }

    // MARK: - End-to-End CoreAudio Ogg/Opus Decode & NativeAudioEngine

    func testRealOggOpusDecodeSeekAndNativeAudioEngineLoad() async throws {
        let opusURL = try writeRealOggOpusFile(durationSeconds: 0.4)
        defer { try? FileManager.default.removeItem(at: opusURL) }

        // Direct session decode & seek verification.
        let session = try OggOpusDecoderSession(url: opusURL)
        XCTAssertEqual(session.info.format, .opus)
        XCTAssertEqual(session.info.sampleRate, 48_000)
        XCTAssertEqual(session.info.channelCount, 2)
        XCTAssertGreaterThan(session.info.totalFrames, 10_000)

        var decodedFrames: AVAudioFramePosition = 0
        while let buffer = try session.readNextBuffer(frameCapacity: 4_096) {
            decodedFrames += AVAudioFramePosition(buffer.frameLength)
        }
        XCTAssertEqual(decodedFrames, session.info.totalFrames)

        // Seek to halfway and decode remaining frames.
        let midpoint = session.info.totalFrames / 2
        try session.seek(toFrame: midpoint)
        XCTAssertEqual(session.currentFrame, midpoint)
        var tailFrames: AVAudioFramePosition = 0
        while let buffer = try session.readNextBuffer(frameCapacity: 4_096) {
            tailFrames += AVAudioFramePosition(buffer.frameLength)
        }
        XCTAssertEqual(tailFrames, session.info.totalFrames - midpoint)

        // Load through NativeAudioEngine using the default ExtendedAudioDecoderRegistry.shared.
        let engine = NativeAudioEngine()
        try await engine.load(url: opusURL)
        let duration = await engine.durationSeconds
        XCTAssertEqual(duration, session.info.durationSeconds, accuracy: 0.01)

        try await engine.seek(to: duration / 2)
        let seekPos = await engine.currentTimeSeconds
        XCTAssertEqual(seekPos, duration / 2, accuracy: 0.01)

        try await engine.setRate(1.5)
        try await engine.applyEQPreset(EQPreset(name: "TestEQ", gains: [2, 1, 0, -1, 0, 1, 2, 1, 0, 0]))
        await engine.stop()
    }

    // MARK: - Pluggable Decoder Registry for APE / WV / OGG

    func testCustomExtendedDecoderFactoryDrivesNativeAudioEngineForWavPackAndAPE() async throws {
        let wvURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-test-\(UUID().uuidString).wv")
        let wvData = makeWavPackHeader(sampleRateIndex: 10, bytesPerSample: 2, isMono: false, totalSamples: 48_000)
        try wvData.write(to: wvURL)
        defer { try? FileManager.default.removeItem(at: wvURL) }

        // Without a registered WavPack backend, registry reports a descriptive load error.
        let emptyRegistry = ExtendedAudioDecoderRegistry(factories: [OggOpusDecoderFactory()])
        XCTAssertThrowsError(try emptyRegistry.openSession(url: wvURL))

        // Register a pluggable PCM decoder factory and load through NativeAudioEngine.
        let registry = ExtendedAudioDecoderRegistry(factories: [OggOpusDecoderFactory()])
        registry.register(SyntheticExtendedDecoderFactory())

        let engine = NativeAudioEngine(decoderRegistry: registry)
        try await engine.load(url: wvURL)
        let duration = await engine.durationSeconds
        XCTAssertEqual(duration, 1.0, accuracy: 0.01)

        try await engine.seek(to: 0.5)
        let pos = await engine.currentTimeSeconds
        XCTAssertEqual(pos, 0.5, accuracy: 0.01)
        await engine.stop()
    }

    // MARK: - Binary Fixture Builders

    private func writeRealOggOpusFile(durationSeconds: Double) throws -> URL {
        let encodedPackets = try encodeSineWaveToOpusPackets(durationSeconds: durationSeconds)
        var opusHead = Data("OpusHead".utf8)
        opusHead.append(1)                      // version
        opusHead.append(2)                      // channels
        appendUInt16LE(312, to: &opusHead)      // pre-skip
        appendUInt32LE(48_000, to: &opusHead)   // input sample rate
        appendUInt16LE(0, to: &opusHead)        // output gain
        opusHead.append(0)                      // channel mapping family

        var opusTags = Data("OpusTags".utf8)
        let vendor = Data("PanMusicTest".utf8)
        appendUInt32LE(UInt32(vendor.count), to: &opusTags)
        opusTags.append(vendor)
        appendUInt32LE(0, to: &opusTags)

        let totalGranule = Int64(encodedPackets.count * 960)
        var fileData = Data()
        fileData.append(makeOggPage(headerType: 0x02, granule: 0, sequence: 0, packets: [opusHead]))
        fileData.append(makeOggPage(headerType: 0x00, granule: 0, sequence: 1, packets: [opusTags]))
        fileData.append(makeOggPage(headerType: 0x04, granule: totalGranule, sequence: 2, packets: encodedPackets))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-opus-\(UUID().uuidString).opus")
        try fileData.write(to: url)
        return url
    }

    private func encodeSineWaveToOpusPackets(durationSeconds: Double) throws -> [Data] {
        let sampleRate: Double = 48_000
        let pcmFormat = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2))
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate, mFormatID: kAudioFormatOpus, mFormatFlags: 0,
            mBytesPerPacket: 0, mFramesPerPacket: 960, mBytesPerFrame: 0,
            mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0
        )
        let opusFormat = try XCTUnwrap(AVAudioFormat(streamDescription: &asbd))
        let encoder = try XCTUnwrap(AVAudioConverter(from: pcmFormat, to: opusFormat))

        let packetCount = max(Int((durationSeconds * sampleRate) / 960.0), 4)
        var encodedPackets: [Data] = []
        for packetIdx in 0..<packetCount {
            let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: 960))
            pcm.frameLength = 960
            if let data = pcm.floatChannelData {
                for frame in 0..<960 {
                    let phase = Double(packetIdx * 960 + frame) * 2.0 * .pi * 440.0 / sampleRate
                    let sample = Float(sin(phase) * 0.25)
                    data[0][frame] = sample
                    data[1][frame] = sample
                }
            }
            let compressed = AVAudioCompressedBuffer(format: opusFormat, packetCapacity: 1, maximumPacketSize: 4_000)
            var fed = false
            var convError: NSError?
            encoder.convert(to: compressed, error: &convError) { _, outStatus in
                if fed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                fed = true
                outStatus.pointee = .haveData
                return pcm
            }
            if let convError { throw convError }
            if compressed.byteLength > 0 {
                encodedPackets.append(Data(bytes: compressed.data, count: Int(compressed.byteLength)))
            }
        }
        return encodedPackets
    }

    private func makeOggPage(
        headerType: UInt8,
        granule: Int64,
        sequence: UInt32,
        packets: [Data]
    ) -> Data {
        var segments: [UInt8] = []
        var payload = Data()
        for packet in packets {
            var remaining = packet.count
            while remaining >= 255 {
                segments.append(255)
                remaining -= 255
            }
            segments.append(UInt8(remaining))
            payload.append(packet)
        }
        var page = Data("OggS".utf8)
        page.append(0) // version
        page.append(headerType)
        appendInt64LE(granule, to: &page)
        appendUInt32LE(0x1234_5678, to: &page) // serial
        appendUInt32LE(sequence, to: &page)
        appendUInt32LE(0, to: &page)           // CRC placeholder
        page.append(UInt8(segments.count))
        page.append(contentsOf: segments)
        page.append(payload)
        return page
    }

    private func makeAPEHeader(sampleRate: UInt32, channels: UInt16, bitDepth: UInt16, totalSamples: UInt32) -> Data {
        var data = Data("MAC ".utf8)
        appendUInt16LE(3990, to: &data) // version 3.99
        appendUInt16LE(0, to: &data)    // padding
        appendUInt32LE(52, to: &data)   // descriptor bytes
        data.append(Data(repeating: 0, count: 40)) // rest of 52-byte descriptor
        // 24-byte APE header
        appendUInt16LE(2000, to: &data)         // compression level
        appendUInt16LE(0, to: &data)            // format flags
        appendUInt32LE(73_728, to: &data)       // blocks per frame
        appendUInt32LE(totalSamples % 73_728, to: &data) // final frame blocks
        appendUInt32LE((totalSamples / 73_728) + 1, to: &data) // total frames
        appendUInt16LE(bitDepth, to: &data)
        appendUInt16LE(channels, to: &data)
        appendUInt32LE(sampleRate, to: &data)
        return data
    }

    private func makeWavPackHeader(
        sampleRateIndex: UInt32,
        bytesPerSample: UInt32,
        isMono: Bool,
        totalSamples: UInt32
    ) -> Data {
        var data = Data("wvpk".utf8)
        appendUInt32LE(24, to: &data)           // block size
        appendUInt16LE(0x0410, to: &data)       // version
        appendUInt16LE(0, to: &data)            // track/index
        appendUInt32LE(totalSamples, to: &data) // total samples
        appendUInt32LE(0, to: &data)            // block index
        appendUInt32LE(totalSamples, to: &data) // block samples
        let flags: UInt32 = ((bytesPerSample - 1) & 0x03)
            | (isMono ? 0x04 : 0)
            | ((sampleRateIndex & 0x0F) << 23)
        appendUInt32LE(flags, to: &data)
        appendUInt32LE(0, to: &data)            // crc
        return data
    }

    private func appendUInt16LE(_ value: UInt16, to data: inout Data) {
        data.append(UInt8(value & 0xFF))
        data.append(UInt8((value >> 8) & 0xFF))
    }

    private func appendUInt32LE(_ value: UInt32, to data: inout Data) {
        for shift in stride(from: 0, through: 24, by: 8) {
            data.append(UInt8((value >> shift) & 0xFF))
        }
    }

    private func appendInt64LE(_ value: Int64, to data: inout Data) {
        let bits = UInt64(bitPattern: value)
        for shift in stride(from: 0, through: 56, by: 8) {
            data.append(UInt8((bits >> shift) & 0xFF))
        }
    }
}

/// Synthetic PCM decoder factory verifying pluggable codec integration for APE / WV / OGG Vorbis.
private struct SyntheticExtendedDecoderFactory: ExtendedAudioDecoderFactory {
    let supportedFormats: Set<ExtendedAudioFormat> = [.oggVorbis, .ape, .wavPack]

    func open(url: URL) throws -> any ExtendedAudioDecoderSession {
        guard let info = ExtendedContainerSniffer.inspect(url: url) else {
            throw AudioEngineError.loadFailed(description: "Invalid container")
        }
        return try SyntheticPCMDecoderSession(info: info)
    }
}

private final class SyntheticPCMDecoderSession: ExtendedAudioDecoderSession {
    let info: DecodedAudioStreamInfo
    let processingFormat: AVAudioFormat
    private(set) var currentFrame: AVAudioFramePosition = 0

    init(info: DecodedAudioStreamInfo) throws {
        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: info.sampleRate,
            channels: info.channelCount
        ) else {
            throw AudioEngineError.loadFailed(description: "Invalid PCM format")
        }
        self.info = info
        self.processingFormat = format
    }

    func seek(toFrame frame: AVAudioFramePosition) throws {
        currentFrame = min(max(frame, 0), info.totalFrames)
    }

    func readNextBuffer(frameCapacity: AVAudioFrameCount) throws -> AVAudioPCMBuffer? {
        guard currentFrame < info.totalFrames else { return nil }
        let count = AVAudioFrameCount(min(AVAudioFramePosition(frameCapacity), info.totalFrames - currentFrame))
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: count) else {
            return nil
        }
        buffer.frameLength = count
        currentFrame += AVAudioFramePosition(count)
        return buffer
    }
}
