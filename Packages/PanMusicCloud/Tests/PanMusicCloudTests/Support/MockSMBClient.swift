import Foundation
import PanMusicCloud
import PanMusicCore

/// In-memory `SMBClientProtocol` mock for unit testing `SMBProvider` without a live NAS.
actor MockSMBClient: SMBClientProtocol {
    struct Node: Sendable {
        var isDirectory: Bool
        var data: Data
        var modifiedAt: Date
    }

    struct ConnectionRecord: Equatable, Sendable {
        var shareName: String
        var encrypted: Bool
    }

    private var shares: [SMBShareInfo]
    private var hiddenShares: [SMBShareInfo]
    /// Keyed by share name -> relative path (no leading slash) -> node.
    private var trees: [String: [String: Node]]
    private var currentShare: String?

    var authError: (any Error)?
    var dropNextOperationError: (any Error)?
    private(set) var connectionHistory: [ConnectionRecord] = []
    private(set) var echoCount = 0
    private(set) var disconnectCount = 0

    init(
        shares: [SMBShareInfo] = [SMBShareInfo(name: "Music", comment: "Audio Library")],
        hiddenShares: [SMBShareInfo] = [SMBShareInfo(name: "IPC$", comment: "Remote IPC")],
        trees: [String: [String: Node]] = [:]
    ) {
        self.shares = shares
        self.hiddenShares = hiddenShares
        self.trees = trees
    }

    func setAuthError(_ error: (any Error)?) {
        authError = error
    }

    func setDropNextOperationError(_ error: (any Error)?) {
        dropNextOperationError = error
    }

    func connectShare(name: String, encrypted: Bool) async throws {
        if let authError { throw authError }
        guard shares.contains(where: { $0.name == name }) || trees[name] != nil else {
            throw POSIXError(.ENOENT)
        }
        currentShare = name
        connectionHistory.append(ConnectionRecord(shareName: name, encrypted: encrypted))
    }

    func disconnectShare(gracefully: Bool) async throws {
        currentShare = nil
        disconnectCount += 1
    }

    func echo() async throws {
        try consumeDropErrorIfNeeded()
        _ = try activeShareName()
        echoCount += 1
    }

    func listShares(includeHidden: Bool) async throws -> [SMBShareInfo] {
        if let authError { throw authError }
        return includeHidden ? shares + hiddenShares : shares
    }

    func listDirectory(at relativePath: String) async throws -> [SMBDirectoryEntry] {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let tree = trees[share] ?? [:]
        let cleanParent = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        if !cleanParent.isEmpty {
            guard let dir = tree[cleanParent], dir.isDirectory else {
                throw POSIXError(.ENOENT)
            }
        }

        let parentParts = cleanParent.isEmpty ? [] : cleanParent.split(separator: "/").map(String.init)
        var results: [SMBDirectoryEntry] = []
        for (path, node) in tree {
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == parentParts.count + 1 else { continue }
            guard Array(parts.prefix(parentParts.count)) == parentParts else { continue }
            let name = parts[parts.count - 1]
            results.append(SMBDirectoryEntry(
                name: name,
                relativePath: path,
                isDirectory: node.isDirectory,
                fileSizeBytes: node.isDirectory ? nil : Int64(node.data.count),
                modifiedAt: node.modifiedAt
            ))
        }
        return results
    }

    func itemAttributes(at relativePath: String) async throws -> SMBDirectoryEntry {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if clean.isEmpty {
            return SMBDirectoryEntry(name: share, relativePath: "", isDirectory: true)
        }
        guard let node = trees[share]?[clean] else {
            throw POSIXError(.ENOENT)
        }
        let name = clean.split(separator: "/").last.map(String.init) ?? clean
        return SMBDirectoryEntry(
            name: name,
            relativePath: clean,
            isDirectory: node.isDirectory,
            fileSizeBytes: node.isDirectory ? nil : Int64(node.data.count),
            modifiedAt: node.modifiedAt
        )
    }

    func readBytes(at relativePath: String, byteRange: Range<Int64>?) async throws -> Data {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let node = trees[share]?[clean], !node.isDirectory else {
            throw POSIXError(.ENOENT)
        }
        guard let range = byteRange else { return node.data }
        let lower = max(0, Int(range.lowerBound))
        let upper = min(node.data.count, Int(range.upperBound))
        guard lower <= upper else { return Data() }
        return node.data.subdata(in: lower..<upper)
    }

    func downloadFile(at relativePath: String, to destinationURL: URL) async throws {
        let data = try await readBytes(at: relativePath, byteRange: nil)
        try FileManager.default.createDirectory(
            at: destinationURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: destinationURL, options: .atomic)
    }

    func createDirectory(at relativePath: String) async throws {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        trees[share, default: [:]][clean] = Node(isDirectory: true, data: Data(), modifiedAt: Date())
    }

    func removeItem(at relativePath: String) async throws {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let clean = relativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard trees[share]?[clean] != nil else { throw POSIXError(.ENOENT) }
        let prefix = clean + "/"
        trees[share] = trees[share]?.filter { key, _ in
            key != clean && !key.hasPrefix(prefix)
        }
    }

    func moveItem(from sourceRelativePath: String, to destinationRelativePath: String) async throws {
        try consumeDropErrorIfNeeded()
        let share = try activeShareName()
        let src = sourceRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let dst = destinationRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let node = trees[share]?.removeValue(forKey: src) else {
            throw POSIXError(.ENOENT)
        }
        trees[share, default: [:]][dst] = node
    }

    // MARK: - Helpers

    private func activeShareName() throws -> String {
        guard let currentShare else { throw POSIXError(.ENOTCONN) }
        return currentShare
    }

    private func consumeDropErrorIfNeeded() throws {
        if let error = dropNextOperationError {
            dropNextOperationError = nil
            currentShare = nil
            throw error
        }
    }
}

/// Deterministic `SMBBonjourBrowserProtocol` fake for testing `SMBBonjourDiscovery`.
final class FakeSMBBonjourBrowser: SMBBonjourBrowserProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var updateHandler: (@Sendable ([DiscoveredSMBServer]) -> Void)?
    private var errorHandler: (@Sendable (any Error) -> Void)?
    private var resolveHandler: (@Sendable (DiscoveredSMBServer) async throws -> DiscoveredSMBServer)?

    private(set) var startCount = 0
    private(set) var stopCount = 0

    func setResolveHandler(
        _ handler: @escaping @Sendable (DiscoveredSMBServer) async throws -> DiscoveredSMBServer
    ) {
        lock.lock()
        resolveHandler = handler
        lock.unlock()
    }

    func startBrowsing(
        onUpdate: @Sendable @escaping ([DiscoveredSMBServer]) -> Void,
        onError: @Sendable @escaping (any Error) -> Void
    ) {
        lock.lock()
        startCount += 1
        updateHandler = onUpdate
        errorHandler = onError
        lock.unlock()
    }

    func stopBrowsing() {
        lock.lock()
        stopCount += 1
        updateHandler = nil
        errorHandler = nil
        lock.unlock()
    }

    func emit(_ servers: [DiscoveredSMBServer]) {
        lock.lock()
        let handler = updateHandler
        lock.unlock()
        handler?(servers)
    }

    func emitError(_ error: any Error) {
        lock.lock()
        let handler = errorHandler
        lock.unlock()
        handler?(error)
    }

    func resolve(server: DiscoveredSMBServer, timeout: Duration) async throws -> DiscoveredSMBServer {
        let handler = lock.withLock { resolveHandler }
        if let handler {
            return try await handler(server)
        }
        var updated = server
        updated.host = "192.168.1.50"
        updated.port = 445
        return updated
    }
}
