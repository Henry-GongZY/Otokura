import AVFoundation
import XCTest
import PanMusicCore
@testable import PanMusicLibrary

final class MetadataExtractorTests: XCTestCase {
    /// Writes a synthetic multi-second WAV file used as extraction fixture.
    private func writeWav(
        url: URL,
        sampleRate: Double = 44100,
        channels: Int = 2,
        seconds: Double = 2
    ) throws {
        let format = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: AVAudioChannelCount(channels),
                interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frameCount = AVAudioFrameCount(sampleRate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        if let channelData = buffer.floatChannelData {
            let byteCount = Int(frameCount) * MemoryLayout<Float>.size
            for channel in 0..<channels {
                memset(channelData[channel], 0, byteCount)
            }
        }
        try file.write(from: buffer)
    }

    func testExtractsWavQualityDurationAndFallbackTitle() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sample-song-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeWav(url: url, sampleRate: 44100, channels: 2, seconds: 2)

        let extractor = MetadataExtractor()
        let metadata = try await extractor.extract(from: url)

        XCTAssertTrue(metadata.title.hasPrefix("sample-song"), "Falls back to file name without tags")
        XCTAssertNil(metadata.artist)
        XCTAssertEqual(metadata.quality.format, .wav)
        XCTAssertEqual(metadata.quality.sampleRateHz, 44100)
        XCTAssertEqual(metadata.quality.channelCount, 2)
        XCTAssertEqual(metadata.quality.bitDepth, 32)
        XCTAssertEqual(metadata.durationSeconds, 2.0, accuracy: 0.1)
        let bitrate = try XCTUnwrap(metadata.quality.bitrateKbps)
        XCTAssertGreaterThan(bitrate, 2000, "float32 stereo WAV is high bitrate")
        XCTAssertNil(metadata.artworkData)
    }

    func testExtractsMonoFile() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("mono-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeWav(url: url, sampleRate: 22050, channels: 1, seconds: 1)

        let extractor = MetadataExtractor()
        let metadata = try await extractor.extract(from: url)

        XCTAssertEqual(metadata.quality.sampleRateHz, 22050)
        XCTAssertEqual(metadata.quality.channelCount, 1)
        XCTAssertEqual(metadata.durationSeconds, 1.0, accuracy: 0.1)
    }

    func testRejectsNonAudioFile() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("plain-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("this is not audio".utf8).write(to: url)

        let extractor = MetadataExtractor()
        do {
            _ = try await extractor.extract(from: url)
            XCTFail("Expected unreadableFile error")
        } catch let error as MetadataExtractorError {
            guard case .unreadableFile = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testExtractedMetadataIsSendableAcrossTasks() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("sendable-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try writeWav(url: url, seconds: 1)

        let extractor = MetadataExtractor()
        let detached = Task.detached {
            try await extractor.extract(from: url)
        }
        let metadata = try await detached.value
        XCTAssertEqual(metadata.quality.format, .wav)
    }
}
