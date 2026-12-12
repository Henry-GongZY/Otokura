import Foundation
import PanMusicCore

/// An SMB server discovered on the local network via Bonjour (`_smb._tcp`).
public struct DiscoveredSMBServer: Identifiable, Codable, Hashable, Sendable {
    /// Stable Bonjour service identifier (`<name>.<serviceType>.<domain>`).
    public var id: String
    /// Human-readable Bonjour service name (e.g. `Synology NAS`).
    public var name: String
    /// Bonjour service type (normally `_smb._tcp`).
    public var serviceType: String
    /// Bonjour domain (normally `local.`).
    public var domain: String
    /// Resolved IP address or hostname when endpoint resolution has succeeded.
    public var host: String?
    /// SMB TCP port (defaults to 445 until resolved).
    public var port: Int
    /// Optional Bonjour TXT record metadata (such as NAS model).
    public var txtRecord: [String: String]

    public init(
        name: String,
        serviceType: String = SMBBonjourDiscovery.smbServiceType,
        domain: String = "local.",
        host: String? = nil,
        port: Int = 445,
        txtRecord: [String: String] = [:]
    ) {
        self.id = "\(name).\(serviceType).\(domain)"
        self.name = name
        self.serviceType = serviceType
        self.domain = domain
        self.host = host
        self.port = port
        self.txtRecord = txtRecord
    }

    /// Suggested `smb://` URL built from the resolved `host` (if available) and `port`.
    public var suggestedURL: URL? {
        guard let host, !host.isEmpty else { return nil }
        var components = URLComponents()
        components.scheme = "smb"
        components.host = host
        if port > 0, port != 445 {
            components.port = port
        }
        return components.url
    }

    /// Convenience builder creating an `SMBConfiguration` targeting this server.
    public func configuration(
        shareName: String = "",
        username: String = "",
        password: String = "",
        domain: String = "",
        requireEncryption: Bool = false
    ) -> SMBConfiguration? {
        guard let host, !host.isEmpty else { return nil }
        return SMBConfiguration(
            host: host,
            port: port == 445 ? nil : port,
            shareName: shareName,
            username: username,
            password: password,
            domain: domain,
            requireEncryption: requireEncryption
        )
    }
}

/// Low-level Bonjour browser and endpoint resolver abstraction.
///
/// Production code uses `NWSMBBonjourBrowser` (`Network.framework`); tests inject
/// a fake browser to exercise discovery lifecycle, deduplication, and resolution.
public protocol SMBBonjourBrowserProtocol: Sendable {
    /// Starts browsing for `_smb._tcp` services, invoking `onUpdate` on changes.
    func startBrowsing(
        onUpdate: @Sendable @escaping ([DiscoveredSMBServer]) -> Void,
        onError: @Sendable @escaping (any Error) -> Void
    )
    /// Stops active browsing and releases network resources.
    func stopBrowsing()
    /// Resolves a discovered Bonjour service to its concrete host/IP and port.
    func resolve(server: DiscoveredSMBServer, timeout: Duration) async throws -> DiscoveredSMBServer
}

/// Coordinates Bonjour `_smb._tcp` LAN discovery and on-demand host/port resolution.
public actor SMBBonjourDiscovery {
    /// Standard Bonjour service type advertised by SMB file servers (NAS, macOS, Samba, Windows).
    public static let smbServiceType = "_smb._tcp"

    private let browser: any SMBBonjourBrowserProtocol
    private var serversByID: [String: DiscoveredSMBServer] = [:]
    private var continuations: [UUID: AsyncStream<[DiscoveredSMBServer]>.Continuation] = [:]
    private var isBrowsing = false
    private var lastErrorDescription: String?

    /// Creates a discovery service backed by `NWSMBBonjourBrowser`.
    public init(domain: String? = nil, includePeerToPeer: Bool = false) {
        self.browser = NWSMBBonjourBrowser(
            serviceType: Self.smbServiceType,
            domain: domain,
            includePeerToPeer: includePeerToPeer
        )
    }

    /// Creates a discovery service with an injected browser (for testing).
    public init(browser: any SMBBonjourBrowserProtocol) {
        self.browser = browser
    }

    /// Returns the most recently discovered servers sorted stably by display name.
    public func currentServers() -> [DiscoveredSMBServer] {
        sortedServers()
    }

    /// Returns the most recent browser error description, if any.
    public func lastError() -> String? {
        lastErrorDescription
    }

    /// Starts browsing for `_smb._tcp` servers and streams deduplicated snapshots as devices change.
    public func startBrowsing() -> AsyncStream<[DiscoveredSMBServer]> {
        let token = UUID()
        return AsyncStream { continuation in
            continuations[token] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeConsumer(token: token) }
            }

            if !serversByID.isEmpty {
                continuation.yield(sortedServers())
            }
            startUnderlyingBrowserIfNeeded()
        }
    }

    /// Stops browsing and finishes all active discovery streams.
    public func stopBrowsing() {
        browser.stopBrowsing()
        isBrowsing = false
        let active = continuations.values
        continuations.removeAll()
        for continuation in active {
            continuation.finish()
        }
    }

    /// Performs a bounded discovery scan for `timeout` and returns all SMB servers observed.
    public func discover(timeout: Duration = .seconds(3)) async -> [DiscoveredSMBServer] {
        let stream = startBrowsing()
        let collector = Task<[DiscoveredSMBServer], Never> {
            var latest: [DiscoveredSMBServer] = []
            for await snapshot in stream {
                latest = snapshot
            }
            return latest
        }
        try? await Task.sleep(for: timeout)
        stopBrowsing()
        return await collector.value
    }

    /// Resolves `server` to its concrete LAN host/IP and port, updating the cached snapshot.
    public func resolve(
        _ server: DiscoveredSMBServer,
        timeout: Duration = .seconds(5)
    ) async throws -> DiscoveredSMBServer {
        let resolved = try await browser.resolve(server: server, timeout: timeout)
        serversByID[resolved.id] = resolved
        broadcast()
        return resolved
    }

    // MARK: - Internal state handling

    private func startUnderlyingBrowserIfNeeded() {
        guard !isBrowsing else { return }
        isBrowsing = true
        lastErrorDescription = nil
        browser.startBrowsing(
            onUpdate: { [weak self] discovered in
                Task { await self?.applyUpdate(discovered) }
            },
            onError: { [weak self] error in
                Task { await self?.recordError(error) }
            }
        )
    }

    private func applyUpdate(_ discovered: [DiscoveredSMBServer]) {
        var next: [String: DiscoveredSMBServer] = [:]
        for var server in discovered {
            // Preserve previously resolved host/port when Bonjour refreshes TXT or interface metadata.
            if server.host == nil, let existing = serversByID[server.id], let resolvedHost = existing.host {
                server.host = resolvedHost
                server.port = existing.port
            }
            next[server.id] = server
        }
        serversByID = next
        broadcast()
    }

    private func recordError(_ error: any Error) {
        lastErrorDescription = "\(error)"
    }

    private func removeConsumer(token: UUID) {
        continuations.removeValue(forKey: token)
        if continuations.isEmpty && isBrowsing {
            browser.stopBrowsing()
            isBrowsing = false
        }
    }

    private func sortedServers() -> [DiscoveredSMBServer] {
        serversByID.values.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.id < rhs.id
        }
    }

    private func broadcast() {
        let snapshot = sortedServers()
        for continuation in continuations.values {
            continuation.yield(snapshot)
        }
    }
}
