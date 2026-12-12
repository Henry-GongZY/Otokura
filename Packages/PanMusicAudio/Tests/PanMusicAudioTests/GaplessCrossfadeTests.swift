import AVFAudio
import Foundation
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicAudio

final class GaplessCrossfadeTests: XCTestCase {
    // MARK: - Mode validation & curve math

    func testCrossfadeDurationValidationAndCurveMath() throws {
        try AudioTransitionMode.off.validate()
        try AudioTransitionMode.gapless.validate()
        try AudioTransitionMode.crossfade(durationSeconds: 1.0).validate()
        try AudioTransitionMode.crossfade(durationSeconds: 10.0).validate()

        XCTAssertThrowsError(try AudioTransitionMode.crossfade(durationSeconds: 0.5).validate())
        XCTAssertThrowsError(try AudioTransitionMode.crossfade(durationSeconds: 10.5).validate())
        XCTAssertThrowsError(try AudioTransitionMode.crossfade(durationSeconds: .nan).validate())

        // Equal-power curve preserves constant energy: out^2 + in^2 == 1.
        let start = CrossfadeCurve.gains(progress: 0.0, curve: .equalPower)
        XCTAssertEqual(start.outgoing, 1.0, accuracy: 1e-5)
        XCTAssertEqual(start.incoming, 0.0, accuracy: 1e-5)

        let mid = CrossfadeCurve.gains(progress: 0.5, curve: .equalPower)
        XCTAssertEqual(mid.outgoing * mid.outgoing + mid.incoming * mid.incoming, 1.0, accuracy: 1e-5)

        let end = CrossfadeCurve.gains(progress: 1.0, curve: .equalPower)
        XCTAssertEqual(end.outgoing, 0.0, accuracy: 1e-5)
        XCTAssertEqual(end.incoming, 1.0, accuracy: 1e-5)

        // Linear curve ramps symmetrically.
        let linearMid = CrossfadeCurve.gains(progress: 0.25, curve: .linear)
        XCTAssertEqual(linearMid.outgoing, 0.75, accuracy: 1e-5)
        XCTAssertEqual(linearMid.incoming, 0.25, accuracy: 1e-5)
    }

    // MARK: - NativeAudioEngine Gapless & Crossfade

    func testEngineRejectsInvalidCrossfadeMode() async throws {
        let engine = NativeAudioEngine()
        await XCTAssertThrowsErrorAsync(try await engine.setTransitionMode(.crossfade(durationSeconds: 0.2)))
        await XCTAssertThrowsErrorAsync(try await engine.setTransitionMode(.crossfade(durationSeconds: 12.0)))
        try await engine.setTransitionMode(.crossfade(durationSeconds: 4.5))
        let mode = await engine.transitionMode
        XCTAssertEqual(mode, .crossfade(durationSeconds: 4.5))
    }

    func testGaplessPreSchedulingSameFormatAdvancesSeamlessly() async throws {
        let track1 = try makeStereoWav(seconds: 0.45, sampleRate: 44_100, channels: 1)
        let track2 = try makeStereoWav(seconds: 0.65, sampleRate: 44_100, channels: 1)
        defer {
            try? FileManager.default.removeItem(at: track1)
            try? FileManager.default.removeItem(at: track2)
        }

        let engine = NativeAudioEngine()
        try await engine.setTransitionMode(.gapless)
        let events = await engine.transitionEventStream()

        try await engine.load(url: track1)
        try await engine.prepareNext(url: track2)
        let stagedBeforePlay = await engine.preloadedNextURL
        XCTAssertEqual(stagedBeforePlay, track2)

        do {
            try await engine.play()
        } catch {
            await engine.stop()
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        let eventTask = Task<AudioTransitionEvent?, Never> {
            for await event in events { return event }
            return nil
        }

        let advanced = await EngineTestAudio.waitUntil(timeout: 4) {
            (await engine.preloadedNextURL) == nil
        }
        XCTAssertTrue(advanced, "Gapless pre-scheduled track should be promoted on Track 1 end")
        let received = await eventTask.value
        XCTAssertEqual(received, .advancedToPreloaded(url: track2))

        let durationAfterAdvance = await engine.durationSeconds
        XCTAssertEqual(durationAfterAdvance, 0.65, accuracy: 0.1)

        // Track 2 should still finish normally when no third track is staged.
        let finished = await EngineTestAudio.waitUntil(timeout: 4) {
            (await engine.currentSnapshot()).status == .finished
        }
        XCTAssertTrue(finished)
        await engine.stop()
    }

    func testGaplessCrossFormatHandoffBetweenMono44kAndStereo48k() async throws {
        let track1 = try makeStereoWav(seconds: 0.4, sampleRate: 44_100, channels: 1)
        let track2 = try makeStereoWav(seconds: 0.5, sampleRate: 48_000, channels: 2)
        defer {
            try? FileManager.default.removeItem(at: track1)
            try? FileManager.default.removeItem(at: track2)
        }

        let engine = NativeAudioEngine()
        try await engine.setTransitionMode(.gapless)
        try await engine.load(url: track1)
        try await engine.prepareNext(url: track2)

        do {
            try await engine.play()
        } catch {
            await engine.stop()
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        let finished = await EngineTestAudio.waitUntil(timeout: 5) {
            (await engine.currentSnapshot()).status == .finished
        }
        XCTAssertTrue(finished)
        let finalDuration = await engine.durationSeconds
        XCTAssertEqual(finalDuration, 0.5, accuracy: 0.1)
        await engine.stop()
    }

    func testCrossfadeTransitionsBetweenTwoTracks() async throws {
        let track1 = try makeStereoWav(seconds: 2.2, sampleRate: 44_100, channels: 2)
        let track2 = try makeStereoWav(seconds: 2.4, sampleRate: 44_100, channels: 2)
        defer {
            try? FileManager.default.removeItem(at: track1)
            try? FileManager.default.removeItem(at: track2)
        }

        let engine = NativeAudioEngine()
        try await engine.setTransitionMode(.crossfade(durationSeconds: 1.0))
        let events = await engine.transitionEventStream()

        try await engine.load(url: track1)
        try await engine.prepareNext(url: track2)

        do {
            try await engine.play()
        } catch {
            await engine.stop()
            throw XCTSkip("No audio output device available in this environment: \(error)")
        }

        // Jump close to the 1.0s crossfade trigger window to keep test runtime fast.
        try await engine.seek(to: 1.1)

        let eventTask = Task<AudioTransitionEvent?, Never> {
            for await event in events { return event }
            return nil
        }

        let promoted = await EngineTestAudio.waitUntil(timeout: 5) {
            (await engine.preloadedNextURL) == nil
        }
        XCTAssertTrue(promoted, "Crossfade should complete and promote Track 2")
        let event = await eventTask.value
        XCTAssertEqual(event, .advancedToPreloaded(url: track2))
        let newDuration = await engine.durationSeconds
        XCTAssertEqual(newDuration, 2.4, accuracy: 0.1)
        await engine.stop()
    }

    // MARK: - PlaybackCoordinator integration

    @MainActor
    func testCoordinatorPreloadsAndReactsToTransitionEvents() async throws {
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let engine = MockPlaybackEngine()
        let coordinator = PlaybackCoordinator(engine: engine, repository: repository)
        await coordinator.waitForObservationStart()

        let tracks = ["Track1", "Track2", "Track3"].map { title in
            Track(title: title, fileName: "\(title).flac", filePath: "/music/\(title).flac")
        }
        try await repository.upsertTracks(tracks)

        try await coordinator.setTransitionMode(.crossfade(durationSeconds: 4.0))
        let engineMode = await engine.transitionMode
        XCTAssertEqual(engineMode, .crossfade(durationSeconds: 4.0))

        await coordinator.setQueue(tracks, startIndex: 0)
        let stagedFirst = await engine.preloadedNextURL
        XCTAssertEqual(stagedFirst, URL(fileURLWithPath: "/music/Track2.flac"))

        // Inserting a "Play Next" track updates the pre-staged URL immediately.
        let inserted = Track(title: "Inserted", fileName: "Inserted.flac", filePath: "/music/Inserted.flac")
        try await repository.upsert(track: inserted)
        coordinator.playNext(inserted)

        let updatedPreload = await waitUntilMainActor {
            (await engine.preloadedNextURL) == URL(fileURLWithPath: "/music/Inserted.flac")
        }
        XCTAssertTrue(updatedPreload)

        // Seamless engine transition advances index, records history, and stages Track2 next.
        await engine.simulateTransitionToPreloaded()
        let advanced = await waitUntilMainActor {
            coordinator.currentIndex == 1 && coordinator.currentTrack?.title == "Inserted"
        }
        XCTAssertTrue(advanced)

        let stagedAfterAdvance = await waitUntilMainActor {
            (await engine.preloadedNextURL) == URL(fileURLWithPath: "/music/Track2.flac")
        }
        XCTAssertTrue(stagedAfterAdvance)

        let history = try await repository.playHistory(limit: 10)
        XCTAssertEqual(history.count, 2)
    }

    // MARK: - Helpers

    private func makeStereoWav(
        seconds: Double,
        sampleRate: Double,
        channels: AVAudioChannelCount
    ) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-transition-\(UUID().uuidString).wav")
        let format = try XCTUnwrap(
            AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: sampleRate,
                channels: channels,
                interleaved: false
            )
        )
        let file = try AVAudioFile(forWriting: url, settings: format.settings)
        let frameCount = AVAudioFrameCount(sampleRate * seconds)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount))
        buffer.frameLength = frameCount
        if let channelData = buffer.floatChannelData {
            for channelIndex in 0..<Int(channels) {
                for frame in 0..<Int(frameCount) {
                    let phase = Double(frame) / sampleRate
                    channelData[channelIndex][frame] = Float(0.15 * sin(2.0 * .pi * 440.0 * phase))
                }
            }
        }
        try file.write(from: buffer)
        return url
    }
}
