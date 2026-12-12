import Foundation
import Network
import PanMusicCore

/// Production `SMBBonjourBrowserProtocol` backed by `NWBrowser` and `NWConnection`.
public final class NWSMBBonjourBrowser: SMBBonjourBrowserProtocol, @unchecked Sendable {
    private let serviceType: String
    private let domain: String?
    private let includePeerToPeer: Bool
    private let queue = DispatchQueue(label: "panmusic.smb.bonjour")
    private let lock = NSLock()
    private var activeBrowser: NWBrowser?

    /// Creates a browser for `serviceType` (defaults to `_smb._tcp`).
    public init(
        serviceType: String = SMBBonjourDiscovery.smbServiceType,
        domain: String? = nil,
        includePeerToPeer: Bool = false
    ) {
        self.serviceType = serviceType
        self.domain = domain
        self.includePeerToPeer = includePeerToPeer
    }

    deinit {
        stopBrowsing()
    }

    public func startBrowsing(
        onUpdate: @Sendable @escaping ([DiscoveredSMBServer]) -> Void,
        onError: @Sendable @escaping (any Error) -> Void
    ) {
        stopBrowsing()

        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = includePeerToPeer
        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: serviceType, domain: domain)
        let browser = NWBrowser(for: descriptor, using: parameters)

        browser.browseResultsChangedHandler = { results, _ in
            let servers = results.compactMap(Self.discoveredServer(from:))
            onUpdate(servers)
        }
        browser.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                onError(CloudProviderError.network(description: "Bonjour browse failed: \(error)"))
            }
        }

        lock.lock()
        activeBrowser = browser
        lock.unlock()

        browser.start(queue: queue)
    }

    public func stopBrowsing() {
        lock.lock()
        let browser = activeBrowser
        activeBrowser = nil
        lock.unlock()
        browser?.cancel()
    }

    public func resolve(server: DiscoveredSMBServer, timeout: Duration) async throws -> DiscoveredSMBServer {
        let endpoint = NWEndpoint.service(
            name: server.name,
            type: server.serviceType,
            domain: server.domain,
            interface: nil
        )
        let connection = NWConnection(to: endpoint, using: .tcp)
        let resolveQueue = DispatchQueue(label: "panmusic.smb.bonjour.resolve")
        let gate = ResolutionGate(connection: connection)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.attach(continuation: continuation)
                let timerTask = Task {
                    try? await Task.sleep(for: timeout)
                    gate.finish(with: .failure(CloudProviderError.timedOut))
                }
                gate.attach(timerTask: timerTask)

                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        if let remote = connection.currentPath?.remoteEndpoint,
                           let resolved = Self.extractHostPort(from: remote) {
                            var updated = server
                            updated.host = resolved.host
                            updated.port = resolved.port
                            gate.finish(with: .success(updated))
                        } else {
                            let msg = "Unable to resolve SMB endpoint for \(server.name)"
                            gate.finish(with: .failure(CloudProviderError.network(description: msg)))
                        }
                    case .failed(let error):
                        let msg = "SMB endpoint resolution failed: \(error)"
                        gate.finish(with: .failure(CloudProviderError.network(description: msg)))
                    case .cancelled:
                        gate.finish(with: .failure(CloudProviderError.cancelled))
                    default:
                        break
                    }
                }
                connection.start(queue: resolveQueue)
            }
        } onCancel: {
            gate.finish(with: .failure(CloudProviderError.cancelled))
        }
    }

    // MARK: - Parsing helpers

    static func discoveredServer(from result: NWBrowser.Result) -> DiscoveredSMBServer? {
        guard case .service(let name, let type, let domain, _) = result.endpoint else {
            return nil
        }
        var txt: [String: String] = [:]
        if case .bonjour(let record) = result.metadata {
            txt = record.dictionary
        }
        return DiscoveredSMBServer(
            name: name,
            serviceType: type,
            domain: domain,
            txtRecord: txt
        )
    }

    static func extractHostPort(from endpoint: NWEndpoint) -> (host: String, port: Int)? {
        guard case .hostPort(let host, let port) = endpoint else { return nil }
        let rawHost: String
        switch host {
        case .name(let name, _):
            rawHost = name
        case .ipv4(let address):
            rawHost = Self.stripInterfaceScope("\(address)")
        case .ipv6(let address):
            rawHost = Self.stripInterfaceScope("\(address)")
        @unknown default:
            return nil
        }
        guard !rawHost.isEmpty else { return nil }
        return (rawHost, Int(port.rawValue))
    }

    /// Removes trailing `%en0` interface scope suffixes from IPv6/IPv4 address strings.
    static func stripInterfaceScope(_ address: String) -> String {
        if let percent = address.firstIndex(of: "%") {
            return String(address[..<percent])
        }
        return address
    }
}

/// Ensures an endpoint-resolution continuation resumes exactly once and always cancels its connection.
private final class ResolutionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var pendingResult: Result<DiscoveredSMBServer, any Error>?
    private var continuation: CheckedContinuation<DiscoveredSMBServer, any Error>?
    private var timerTask: Task<Void, Never>?
    private let connection: NWConnection

    init(connection: NWConnection) {
        self.connection = connection
    }

    func attach(continuation: CheckedContinuation<DiscoveredSMBServer, any Error>) {
        lock.lock()
        if let result = pendingResult {
            pendingResult = nil
            lock.unlock()
            continuation.resume(with: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func attach(timerTask: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            timerTask.cancel()
            return
        }
        self.timerTask = timerTask
        lock.unlock()
    }

    func finish(with result: Result<DiscoveredSMBServer, any Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let timer = timerTask
        timerTask = nil
        if cont == nil {
            pendingResult = result
        }
        lock.unlock()

        timer?.cancel()
        connection.stateUpdateHandler = nil
        connection.cancel()
        cont?.resume(with: result)
    }
}
