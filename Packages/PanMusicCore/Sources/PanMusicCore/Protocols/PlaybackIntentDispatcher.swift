import Foundation

/// Outcome surfaced by `PlaybackIntentDispatcher` for Siri spoken feedback and diagnostics.
public struct PlaybackIntentOutcome: Equatable, Hashable, Sendable {
    public var succeeded: Bool
    public var dialogMessage: String
    public var updatedState: WidgetPlaybackState

    public init(succeeded: Bool, dialogMessage: String, updatedState: WidgetPlaybackState) {
        self.succeeded = succeeded
        self.dialogMessage = dialogMessage
        self.updatedState = updatedState
    }
}

/// Main-actor handler implemented by `AppModel` to execute Siri and WidgetKit commands.
@MainActor
public protocol PlaybackIntentHandling: AnyObject, Sendable {
    func perform(intentCommand: WidgetPlaybackCommand) async -> PlaybackIntentOutcome
}

/// Process-wide bridge routing `AppIntent` executions to the active `AppModel`
/// (or queueing into `WidgetPlaybackStore` if invoked before `AppModel` finishes bootstrapping).
@MainActor
public final class PlaybackIntentDispatcher {
    public static let shared = PlaybackIntentDispatcher()

    private let store: WidgetPlaybackStore
    private weak var handler: (any PlaybackIntentHandling)?

    public init(store: WidgetPlaybackStore = .shared) {
        self.store = store
    }

    /// Registers the active `AppModel` handler and drains any commands queued prior to launch.
    public func register(handler: any PlaybackIntentHandling) async {
        self.handler = handler
        let pending = store.consumePendingCommands()
        for command in pending {
            let outcome = await handler.perform(intentCommand: command)
            store.saveState(outcome.updatedState)
        }
    }

    /// Unregisters the active handler (primarily for test isolation).
    public func unregisterHandler() {
        handler = nil
    }

    /// Dispatches `command` immediately if a handler is registered; otherwise persists
    /// it in `WidgetPlaybackStore` to execute as soon as `AppModel` attaches.
    @discardableResult
    public func dispatch(_ command: WidgetPlaybackCommand) async -> PlaybackIntentOutcome {
        if let handler {
            let outcome = await handler.perform(intentCommand: command)
            store.saveState(outcome.updatedState)
            return outcome
        }
        store.enqueueCommand(command)
        let currentState = store.loadState()
        return PlaybackIntentOutcome(
            succeeded: true,
            dialogMessage: "正在启动 PanMusic 执行操作",
            updatedState: currentState
        )
    }
}
