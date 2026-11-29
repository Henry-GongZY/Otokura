import Foundation

/// Description of the currently active audio output route.
public struct AudioRouteInfo: Equatable, Hashable, Codable, Sendable {
    /// Human-readable output name (e.g. "Built-in Speaker", "AirPods Pro").
    public var outputName: String
    /// Provider-specific port type identifier.
    public var outputType: String
    /// Whether the output is wireless (Bluetooth/AirPlay).
    public var isWireless: Bool

    public init(outputName: String, outputType: String, isWireless: Bool) {
        self.outputName = outputName
        self.outputType = outputType
        self.isWireless = isWireless
    }
}

/// Why playback was interrupted or paused by the system.
public enum AudioInterruptionReason: Equatable, Hashable, Codable, CaseIterable, Sendable {
    case phoneCall
    case otherDevice
    case headphonesDisconnected
    case other
}

/// Raw system-level audio session events, provider-agnostic.
public enum AudioSessionEvent: Equatable, Sendable {
    case interruptionBegan(reason: AudioInterruptionReason)
    /// `shouldResume` mirrors the system "should resume" interruption option.
    case interruptionEnded(shouldResume: Bool)
    /// `oldDeviceUnavailable` is `true` when the previous output disappeared
    /// (headphones unplugged, Bluetooth device dropped, ...).
    case routeChanged(oldDeviceUnavailable: Bool, newRoute: AudioRouteInfo)
}

/// Async callbacks the coordinator invokes in response to system events.
public struct AudioSessionHandlers: Sendable {
    /// Playback must pause (interruption began, headphones unplugged, ...).
    public var onPause: @Sendable (AudioInterruptionReason) async -> Void
    /// Playback may resume after an interruption ended with `shouldResume`.
    public var onResume: @Sendable () async -> Void
    /// The output route changed (and playback continues).
    public var onRouteChange: @Sendable (AudioRouteInfo) async -> Void

    public init(
        onPause: @escaping @Sendable (AudioInterruptionReason) async -> Void,
        onResume: @escaping @Sendable () async -> Void,
        onRouteChange: @escaping @Sendable (AudioRouteInfo) async -> Void
    ) {
        self.onPause = onPause
        self.onResume = onResume
        self.onRouteChange = onRouteChange
    }
}

/// Abstraction over the platform audio session so coordinator behavior is
/// testable on platforms without `AVAudioSession` (e.g. macOS test runs).
public protocol AudioSessionSystem: Sendable {
    /// Applies the background `.playback` category configuration.
    func configureForPlayback() async throws

    /// Activates the session (equivalent to `setActive(true)`).
    func activate() async throws

    /// Deactivates the session, notifying other apps when appropriate.
    func deactivate() async

    /// Snapshot of the active output route.
    func currentRouteInfo() async -> AudioRouteInfo

    /// Live stream of system audio session events.
    func events() async -> AsyncStream<AudioSessionEvent>
}

#if !os(iOS)
/// No-op session system for platforms without `AVAudioSession` (e.g. macOS
/// unit tests and AppKit builds).
public struct NoOpAudioSessionSystem: AudioSessionSystem {
    public init() {}

    public func configureForPlayback() async throws {}

    public func activate() async throws {}

    public func deactivate() async {}

    public func currentRouteInfo() async -> AudioRouteInfo {
        AudioRouteInfo(outputName: "Default Output", outputType: "builtin", isWireless: false)
    }

    public func events() async -> AsyncStream<AudioSessionEvent> {
        AsyncStream { $0.finish() }
    }
}
#endif
