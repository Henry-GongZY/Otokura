import Foundation
import XCTest
@testable import PanMusicCore

final class WidgetPlaybackAndIntentTests: XCTestCase {
    private func makeIsolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "com.panmusic.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        return (defaults, suite)
    }

    func testWidgetPlaybackStateProgressAndCodableRoundTrip() throws {
        let state = WidgetPlaybackState(
            trackID: UUID(),
            title: "Song A",
            artist: "Artist B",
            album: "Album C",
            isPlaying: true,
            elapsedSeconds: 90,
            durationSeconds: 180,
            formatLabel: "FLAC 24-bit",
            artworkJPEGData: Data([0xFF, 0xD8, 0xFF])
        )
        XCTAssertEqual(state.progress, 0.5, accuracy: 1e-6)
        XCTAssertEqual(WidgetPlaybackState(elapsedSeconds: 500, durationSeconds: 100).progress, 1.0)
        XCTAssertEqual(WidgetPlaybackState(elapsedSeconds: 10, durationSeconds: 0).progress, 0.0)

        let data = try JSONEncoder().encode(state)
        let decoded = try JSONDecoder().decode(WidgetPlaybackState.self, from: data)
        XCTAssertEqual(decoded, state)
    }

    func testWidgetPlaybackStorePersistsStateAndDrainsCommandsAtomically() throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WidgetPlaybackStore(userDefaults: defaults)
        XCTAssertEqual(store.loadState().title, "未在播放")

        let saved = WidgetPlaybackState(title: "Nocturne", artist: "Chopin", isPlaying: true)
        store.saveState(saved)
        XCTAssertEqual(store.loadState().title, "Nocturne")
        XCTAssertTrue(store.loadState().isPlaying)

        store.enqueueCommand(.playFavorites)
        store.enqueueCommand(.setSleepTimer(minutes: 15))
        XCTAssertEqual(store.consumePendingCommands(), [.playFavorites, .setSleepTimer(minutes: 15)])
        XCTAssertTrue(store.consumePendingCommands().isEmpty)

        store.clear()
        XCTAssertEqual(store.loadState().title, "未在播放")
    }

    @MainActor
    func testIntentDispatcherQueuesBeforeRegistrationAndDrainsOnRegister() async throws {
        let (defaults, suite) = try makeIsolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = WidgetPlaybackStore(userDefaults: defaults)
        let dispatcher = PlaybackIntentDispatcher(store: store)

        // Dispatch before any handler is attached -> buffered into store.
        let bufferedOutcome = await dispatcher.dispatch(.nextTrack)
        XCTAssertTrue(bufferedOutcome.succeeded)

        let handler = RecordingIntentHandler()
        await dispatcher.register(handler: handler)
        XCTAssertEqual(handler.receivedCommands, [.nextTrack])

        // Dispatch after handler registration -> executed immediately and state saved.
        let liveOutcome = await dispatcher.dispatch(.playFavorites)
        XCTAssertEqual(liveOutcome.dialogMessage, "Handled playFavorites")
        XCTAssertEqual(handler.receivedCommands, [.nextTrack, .playFavorites])
        XCTAssertEqual(store.loadState().title, "Mock Track")
        XCTAssertTrue(store.loadState().isPlaying)
    }
}

@MainActor
private final class RecordingIntentHandler: PlaybackIntentHandling {
    private(set) var receivedCommands: [WidgetPlaybackCommand] = []

    func perform(intentCommand: WidgetPlaybackCommand) async -> PlaybackIntentOutcome {
        receivedCommands.append(intentCommand)
        let state = WidgetPlaybackState(title: "Mock Track", artist: "Mock Artist", isPlaying: true)
        let label = switch intentCommand {
        case .playFavorites: "playFavorites"
        case .nextTrack: "nextTrack"
        default: "other"
        }
        return PlaybackIntentOutcome(succeeded: true, dialogMessage: "Handled \(label)", updatedState: state)
    }
}
