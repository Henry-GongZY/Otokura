import Foundation
import MediaPlayer
import XCTest
import PanMusicCore
import PanMusicLibrary
@testable import PanMusicAudio

@MainActor
final class NowPlayingBridgeTests: XCTestCase {
    private func makeTrack() -> Track {
        Track(
            title: "Nocturne",
            artist: "Chopin",
            album: "Nights",
            genre: "Classical",
            durationSeconds: 245,
            fileName: "nocturne.mp3")
    }

    private func makeJPEGData() -> Data {
        let width = 16
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let context = CGContext(
            data: nil, width: width, height: width, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: width))

        let output = NSMutableData()
        if let image = context?.makeImage(),
           let destination = CGImageDestinationCreateWithData(
               output, UTType.jpeg.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(destination, image, nil)
            CGImageDestinationFinalize(destination)
        }
        return output as Data
    }

    func testUpdateMetadataPopulatesNowPlayingInfo() {
        let bridge = NowPlayingBridge()
        bridge.updateMetadata(track: makeTrack(), artworkImage: nil)

        XCTAssertEqual(bridge.nowPlayingInfo[MPMediaItemPropertyTitle] as? String, "Nocturne")
        XCTAssertEqual(bridge.nowPlayingInfo[MPMediaItemPropertyArtist] as? String, "Chopin")
        XCTAssertEqual(bridge.nowPlayingInfo[MPMediaItemPropertyAlbumTitle] as? String, "Nights")
        XCTAssertEqual(bridge.nowPlayingInfo[MPMediaItemPropertyPlaybackDuration] as? Double, 245)
        XCTAssertNil(bridge.nowPlayingInfo[MPMediaItemPropertyArtwork])
    }

    func testUpdateMetadataAcceptsArtwork() {
        let bridge = NowPlayingBridge()
        let image = ArtworkImage(data: makeJPEGData())
        bridge.updateMetadata(track: makeTrack(), artworkImage: image)
        XCTAssertNotNil(bridge.nowPlayingInfo[MPMediaItemPropertyArtwork])
    }

    func testUpdateProgressPublishesElapsedAndRate() {
        let bridge = NowPlayingBridge()
        bridge.updateMetadata(track: makeTrack(), artworkImage: nil)

        bridge.updateProgress(PlaybackSnapshot(
            status: .playing, currentTimeSeconds: 42.5, durationSeconds: 245, rate: 1.5))
        XCTAssertEqual(bridge.nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 42.5)
        XCTAssertEqual(bridge.nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Float, 1.5)

        bridge.updateProgress(PlaybackSnapshot(
            status: .paused, currentTimeSeconds: 42.5, durationSeconds: 245, rate: 1.5))
        XCTAssertEqual(bridge.nowPlayingInfo[MPNowPlayingInfoPropertyPlaybackRate] as? Float, 0.0)
    }

    func testClearEmptiesInfo() {
        let bridge = NowPlayingBridge()
        bridge.updateMetadata(track: makeTrack(), artworkImage: nil)
        bridge.clear()
        XCTAssertTrue(bridge.nowPlayingInfo.isEmpty)
    }

    func testMetadataWithoutTrackClearsStaleFields() {
        let bridge = NowPlayingBridge()
        bridge.updateMetadata(track: makeTrack(), artworkImage: nil)
        bridge.updateMetadata(track: nil, artworkImage: nil)
        XCTAssertTrue(bridge.nowPlayingInfo.isEmpty)
    }

    func testRouterExecutesRegisteredActions() async {
        let router = RemoteCommandRouter()
        actor Recorder {
            var calls: [RemoteCommandKind: Double?] = [:]
            func record(_ kind: RemoteCommandKind, position: Double?) {
                calls[kind] = position
            }
        }
        let recorder = Recorder()
        router.actions[.play] = { _ in await recorder.record(.play, position: nil) }
        router.actions[.changePosition] = { position in await recorder.record(.changePosition, position: position) }

        XCTAssertEqual(router.perform(.play), .success)
        XCTAssertEqual(router.perform(.changePosition, position: 12.5), .success)
        XCTAssertEqual(router.perform(.next), .commandFailed, "Unregistered commands fail")

        // Allow spawned Tasks to run.
        try? await Task.sleep(nanoseconds: 100_000_000)
        let calls = await recorder.calls
        XCTAssertNotNil(calls[.play])
        XCTAssertEqual(calls[.changePosition] ?? nil, 12.5)
    }

    func testRegisterCommandsSetsIntervalsAndFlags() {
        let bridge = NowPlayingBridge()
        bridge.registerCommands()
        XCTAssertTrue(bridge.commandsRegistered)
        XCTAssertEqual(bridge.commandCenterSkipIntervalsForward, [NSNumber(value: 15)])
        XCTAssertEqual(bridge.commandCenterSkipIntervalsBackward, [NSNumber(value: 15)])

        bridge.unregisterCommands()
        XCTAssertFalse(bridge.commandsRegistered)
    }

    func testCoordinatorIntegrationPublishesMetadataAndProgress() async throws {
        let engine = MockPlaybackEngine()
        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let bridge = NowPlayingBridge()
        let coordinator = PlaybackCoordinator(
            engine: engine,
            repository: repository,
            nowPlayingBridge: bridge)
        await coordinator.waitForObservationStart()
        coordinator.attachNowPlaying(bridge)
        for kind in RemoteCommandKind.allCases {
            XCTAssertNotNil(bridge.router.actions[kind], "Missing wiring for \(kind)")
        }

        let track = Track(
            title: "Bridge Song", artist: "A", album: "B", durationSeconds: 200,
            fileName: "b.mp3", filePath: "/local/b.mp3")
        try await repository.upsert(track: track)
        await coordinator.setQueue([track])
        await coordinator.play(at: 0)

        let metadataSet = await waitUntilMainActor(timeout: 2) {
            self.coordinatorNowPlayingTitle(bridge) == "Bridge Song"
        }
        XCTAssertTrue(metadataSet, "Metadata must be published on play")

        bridge.updateProgress(PlaybackSnapshot(
            status: .playing, currentTimeSeconds: 30, durationSeconds: 200, rate: 1.0))
        XCTAssertEqual(bridge.nowPlayingInfo[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double, 30)

        await coordinator.clearQueue()
        XCTAssertTrue(bridge.nowPlayingInfo.isEmpty, "Clearing the queue clears Now Playing")
    }

    private func coordinatorNowPlayingTitle(_ bridge: NowPlayingBridge) -> String? {
        bridge.nowPlayingInfo[MPMediaItemPropertyTitle] as? String
    }
}
