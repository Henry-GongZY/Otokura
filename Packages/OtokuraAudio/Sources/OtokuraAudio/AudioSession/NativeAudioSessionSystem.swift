#if os(iOS)
import AVFAudio
import Foundation

/// `AudioSessionSystem` implementation backed by `AVAudioSession`.
///
/// Configuration activates the `.playback` category (required for the
/// `UIBackgroundModes: [audio]` entitlement) and relays interruption and
/// route-change notifications into `AudioSessionEvent` values.
public final class NativeAudioSessionSystem: AudioSessionSystem, @unchecked Sendable {
    private var continuation: AsyncStream<AudioSessionEvent>.Continuation?
    private let continuationLock = NSLock()

    public init() {}

    public func configureForPlayback() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, options: [])
    }

    public func activate() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setActive(true)
    }

    public func deactivate() async {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
    }

    public func currentRouteInfo() async -> AudioRouteInfo {
        Self.routeInfo(from: AVAudioSession.sharedInstance())
    }

    public func events() async -> AsyncStream<AudioSessionEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: AudioSessionEvent.self)
        let previous = swapContinuation(continuation)
        previous?.finish()

        let interruptionTask = Task {
            for await notification in NotificationCenter.default.notifications(
                named: AVAudioSession.interruptionNotification) {
                if let event = Self.interruptionEvent(from: notification.userInfo) {
                    continuation.yield(event)
                }
            }
        }
        let routeTask = Task {
            for await notification in NotificationCenter.default.notifications(
                named: AVAudioSession.routeChangeNotification) {
                if let event = Self.routeChangeEvent(from: notification.userInfo) {
                    continuation.yield(event)
                }
            }
        }
        continuation.onTermination = { _ in
            interruptionTask.cancel()
            routeTask.cancel()
        }
        return stream
    }

    /// Replaces the active continuation; synchronous so `NSLock` is usable.
    private func swapContinuation(_ new: AsyncStream<AudioSessionEvent>.Continuation)
        -> AsyncStream<AudioSessionEvent>.Continuation? {
        continuationLock.lock()
        defer { continuationLock.unlock() }
        let previous = continuation
        continuation = new
        return previous
    }

    // MARK: - Notification mapping

    private static func interruptionEvent(from userInfo: [AnyHashable: Any]?) -> AudioSessionEvent? {
        guard let rawType = userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else {
            return nil
        }
        switch type {
        case .began:
            // AVAudioSession does not expose a phone-call reason; callers only
            // need "something interrupted playback".
            return .interruptionBegan(reason: .other)
        case .ended:
            let rawOptions = userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            return .interruptionEnded(shouldResume: options.contains(.shouldResume))
        @unknown default:
            return nil
        }
    }

    private static func routeChangeEvent(from userInfo: [AnyHashable: Any]?) -> AudioSessionEvent? {
        guard let rawReason = userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else {
            return nil
        }
        switch reason {
        case .oldDeviceUnavailable:
            return .routeChanged(
                oldDeviceUnavailable: true,
                newRoute: routeInfo(from: AVAudioSession.sharedInstance()))
        case .newDeviceAvailable, .categoryChange, .routeConfigurationChange, .override,
             .noSuitableRouteForCategory:
            return .routeChanged(
                oldDeviceUnavailable: false,
                newRoute: routeInfo(from: AVAudioSession.sharedInstance()))
        default:
            return nil
        }
    }

    private static func routeInfo(from session: AVAudioSession) -> AudioRouteInfo {
        guard let output = session.currentRoute.outputs.first else {
            return AudioRouteInfo(outputName: "No Output", outputType: "none", isWireless: false)
        }
        let wirelessPorts: Set<AVAudioSession.Port> = [
            .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .airPlay,
        ]
        return AudioRouteInfo(
            outputName: output.portName,
            outputType: output.portType.rawValue,
            isWireless: wirelessPorts.contains(output.portType))
    }
}
#endif
