import XCTest
@testable import PanMusicCore

final class AudioEngineProtocolTests: XCTestCase {
    func testLoadAndPlayRecordsState() async throws {
        let engine = RecordingAudioEngine()
        let url = URL(fileURLWithPath: "/tmp/song.mp3")
        try await engine.load(url: url)
        try await engine.play()

        let snapshot = await engine.currentSnapshot()
        XCTAssertEqual(snapshot.status, .playing)
        let currentTime = await engine.currentTimeSeconds
        XCTAssertEqual(currentTime, 0)
        let duration = await engine.durationSeconds
        XCTAssertEqual(duration, 100)
    }

    func testPlayWithoutLoadThrows() async throws {
        let engine = RecordingAudioEngine()
        do {
            try await engine.play()
            XCTFail("Expected notLoaded")
        } catch let error as AudioEngineError {
            guard case .notLoaded = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testSeekValidation() async throws {
        let engine = RecordingAudioEngine()
        try await engine.load(url: URL(fileURLWithPath: "/tmp/song.mp3"))
        try await engine.seek(to: 42)
        let snapshot = await engine.currentSnapshot()
        XCTAssertEqual(snapshot.currentTimeSeconds, 42, accuracy: 1e-9)

        do {
            try await engine.seek(to: 999)
            XCTFail("Expected seekOutOfRange")
        } catch let error as AudioEngineError {
            guard case .seekOutOfRange = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testRateAndVolumeValidation() async throws {
        let engine = RecordingAudioEngine()
        try await engine.setRate(2.0)
        try await engine.setVolume(0)
        let snapshot = await engine.currentSnapshot()
        XCTAssertEqual(snapshot.rate, 2.0)
        XCTAssertEqual(snapshot.volume, 0)

        await XCTAssertThrowsErrorAsync(try await engine.setRate(2.5))
        await XCTAssertThrowsErrorAsync(try await engine.setVolume(1.5))
    }

    func testEQGainValidationAndPresetApplication() async throws {
        let engine = RecordingAudioEngine()
        try await engine.setEQGain(bandIndex: 0, gainDecibels: 12)
        try await engine.applyEQPreset(EQPreset.builtIn(.flat))
        await XCTAssertThrowsErrorAsync(try await engine.setEQGain(bandIndex: 10, gainDecibels: 0))
        await XCTAssertThrowsErrorAsync(try await engine.setEQGain(bandIndex: -1, gainDecibels: 0))
        await XCTAssertThrowsErrorAsync(try await engine.setEQGain(bandIndex: 0, gainDecibels: 13))
    }

    func testSnapshotStreamYieldsTransitions() async throws {
        let engine = RecordingAudioEngine()
        let stream = await engine.snapshotStream()
        try await engine.load(url: URL(fileURLWithPath: "/tmp/song.mp3"))
        try await engine.play()
        await engine.pause()

        var statuses: [PlaybackStatus] = []
        for await snapshot in stream {
            statuses.append(snapshot.status)
            if statuses.count == 3 { break }
        }
        XCTAssertEqual(statuses, [.idle, .playing, .paused])
    }

    func testLoadRejectsRemoteURL() async throws {
        let engine = RecordingAudioEngine()
        let remoteURL = URL(string: "https://example.com/song.mp3") ?? URL(fileURLWithPath: "/tmp/f")
        do {
            try await engine.load(url: remoteURL)
            XCTFail("Expected loadFailed")
        } catch let error as AudioEngineError {
            guard case .loadFailed = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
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
