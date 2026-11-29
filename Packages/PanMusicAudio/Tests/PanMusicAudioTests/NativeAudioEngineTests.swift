import AVFAudio
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
import PanMusicCore
@testable import PanMusicAudio

/// Utilities shared by audio engine tests: synthetic WAV fixtures.
enum EngineTestAudio {
    /// Writes a mono float32 WAV of silence (or a steady tone) at `url`.
    static func writeWav(url: URL, sampleRate: Double = 44100, seconds: Double) throws {
        let format = try XCTUnwrap(
            AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frameCount = AVAudioFrameCount(sampleRate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        if let channel = buffer.floatChannelData?[0] {
            let frequency = 440.0
            let twoPi = 2.0 * Double.pi
            for frame in 0..<Int(frameCount) {
                // Quiet sine so the buffer contains actual audio content.
                let phase = Double(frame) / sampleRate
                channel[frame] = Float(0.2 * sin(twoPi * frequency * phase))
            }
        }
        try file.write(from: buffer)
    }

    /// Polls until `condition` holds or the timeout elapses.
    static func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: @escaping () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }
}

final class NativeAudioEngineTests: XCTestCase {
    private var engine: NativeAudioEngine!

    override func setUp() async throws {
        engine = NativeAudioEngine()
    }

    override func tearDown() async throws {
        await engine.stop()
        engine = nil
    }

    private func makeWav(seconds: Double, sampleRate: Double = 44100) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("engine-\(UUID().uuidString).wav")
        try EngineTestAudio.writeWav(url: url, sampleRate: sampleRate, seconds: seconds)
        return url
    }

    func testLoadReportsDurationAndStoppedState() async throws {
        let url = try makeWav(seconds: 2)
        try await engine.load(url: url)

        let duration = await engine.durationSeconds
        XCTAssertEqual(duration, 2.0, accuracy: 0.1)
        let snapshot = await engine.currentSnapshot()
        XCTAssertEqual(snapshot.status, .stopped)
        let currentTime = await engine.currentTimeSeconds
        XCTAssertEqual(currentTime, 0, accuracy: 1e-6)
    }

    func testPlayWithoutLoadThrows() async {
        do {
            try await engine.play()
            XCTFail("Expected notLoaded")
        } catch let error as AudioEngineError {
            guard case .notLoaded = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }

    func testTransportTransitions() async throws {
        let url = try makeWav(seconds: 3)
        try await engine.load(url: url)

        do {
            try await engine.play()
        } catch {
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        let playing = await EngineTestAudio.waitUntil { (await self.engine.currentSnapshot()).status == .playing }
        XCTAssertTrue(playing)

        await engine.pause()
        let paused = await engine.currentSnapshot()
        XCTAssertEqual(paused.status, .paused)

        try await engine.seek(to: 2.0)
        let seeked = await engine.currentTimeSeconds
        XCTAssertEqual(seeked, 2.0, accuracy: 0.2)

        await engine.stop()
        let stopped = await engine.currentSnapshot()
        XCTAssertEqual(stopped.status, .stopped)
        let resetTime = await engine.currentTimeSeconds
        XCTAssertEqual(resetTime, 0, accuracy: 1e-6)
    }

    func testPlaybackTimeAdvances() async throws {
        let url = try makeWav(seconds: 3)
        try await engine.load(url: url)

        do {
            try await engine.play()
        } catch {
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        let advanced = await EngineTestAudio.waitUntil { (await self.engine.currentTimeSeconds) > 0.3 }
        XCTAssertTrue(advanced, "Playback clock should advance while playing")
    }

    func testNaturalFinishReportsFinished() async throws {
        let url = try makeWav(seconds: 0.5)
        try await engine.load(url: url)

        do {
            try await engine.play()
        } catch {
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        let finished = await EngineTestAudio.waitUntil(timeout: 5) {
            (await self.engine.currentSnapshot()).status == .finished
        }
        XCTAssertTrue(finished, "Short file should report finished status")
    }

    func testRateAndVolumeValidation() async throws {
        let url = try makeWav(seconds: 1)
        try await engine.load(url: url)

        try await engine.setRate(2.0)
        try await engine.setVolume(0.5)
        let snapshot = await engine.currentSnapshot()
        XCTAssertEqual(snapshot.rate, 2.0)
        XCTAssertEqual(snapshot.volume, 0.5)

        await XCTAssertThrowsErrorAsync(try await engine.setRate(0.3))
        await XCTAssertThrowsErrorAsync(try await engine.setRate(2.5))
        await XCTAssertThrowsErrorAsync(try await engine.setVolume(1.5))
    }

    func testEQGainValidationAndPresetApplication() async throws {
        try await engine.setEQGain(bandIndex: 0, gainDecibels: 8)
        try await engine.applyEQPreset(EQPreset.builtIn(.bassBoost))
        await XCTAssertThrowsErrorAsync(try await engine.setEQGain(bandIndex: 10, gainDecibels: 0))
        await XCTAssertThrowsErrorAsync(try await engine.setEQGain(bandIndex: 3, gainDecibels: 13))
    }

    func testSeekValidation() async throws {
        let url = try makeWav(seconds: 2)
        try await engine.load(url: url)

        try await engine.seek(to: 1.5)
        let currentTime = await engine.currentTimeSeconds
        XCTAssertEqual(currentTime, 1.5, accuracy: 1e-6)

        await XCTAssertThrowsErrorAsync(try await engine.seek(to: 999))
        await XCTAssertThrowsErrorAsync(try await engine.seek(to: -1))
    }

    func testSnapshotStreamCarriesTransitions() async throws {
        let url = try makeWav(seconds: 2)
        try await engine.load(url: url)
        let stream = await engine.snapshotStream()

        do {
            try await engine.play()
        } catch {
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }
        await engine.pause()

        var statuses: [PlaybackStatus] = []
        for await snapshot in stream {
            statuses.append(snapshot.status)
            if statuses.count >= 3 { break }
        }
        XCTAssertTrue(statuses.contains(.playing), "Stream should carry the playing transition")
        XCTAssertTrue(statuses.contains(.paused), "Stream should carry the paused transition")
    }
}

/// Helper: awaits an async throwing expression and asserts that it throws.
func XCTAssertThrowsErrorAsync<T>(
    _ expression: @autoclosure () async throws -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) async where T: Sendable {
    do {
        _ = try await expression()
        XCTFail("Expected error but call succeeded", file: file, line: line)
    } catch {
        // Expected path.
    }
}
