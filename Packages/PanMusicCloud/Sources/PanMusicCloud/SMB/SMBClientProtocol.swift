import Foundation
import PanMusicCore

/// Low-level SMB v2/v3 transport abstraction.
///
/// Production code uses `AMSMB2ClientAdapter` backed by `AMSMB2.SMB2Manager`;
/// tests inject an in-memory mock to exercise `SMBProvider` without a live NAS.
public protocol SMBClientProtocol: Sendable {
    /// Connects to `shareName` on the configured SMB server.
    func connectShare(name: String, encrypted: Bool) async throws

    /// Disconnects the currently active share session, if any.
    func disconnectShare(gracefully: Bool) async throws

    /// Sends an SMB2 ECHO packet to verify session liveness.
    func echo() async throws

    /// Enumerates shares advertised by the SMB server via `IPC$`.
    func listShares(includeHidden: Bool) async throws -> [SMBShareInfo]

    /// Lists immediate children of `relativePath` (empty string for share root).
    func listDirectory(at relativePath: String) async throws -> [SMBDirectoryEntry]

    /// Fetches metadata for the item at `relativePath`.
    func itemAttributes(at relativePath: String) async throws -> SMBDirectoryEntry

    /// Reads bytes from `relativePath`. Pass `nil` for `byteRange` to read the whole file.
    func readBytes(at relativePath: String, byteRange: Range<Int64>?) async throws -> Data

    /// Downloads the file at `relativePath` directly to local file `destinationURL`.
    func downloadFile(at relativePath: String, to destinationURL: URL) async throws

    /// Creates a directory at `relativePath`.
    func createDirectory(at relativePath: String) async throws

    /// Removes the file or directory at `relativePath` (recursively for directories).
    func removeItem(at relativePath: String) async throws

    /// Moves or renames an item within the connected share.
    func moveItem(from sourceRelativePath: String, to destinationRelativePath: String) async throws
}

/// Maps low-level SMB/POSIX/Foundation errors into `CloudProviderError`.
public enum SMBErrorMapper {
    /// Converts `error` into a typed `CloudProviderError` for `path`.
    public static func map(_ error: any Error, path: String = "/") -> CloudProviderError {
        if let cloudError = error as? CloudProviderError {
            return cloudError
        }
        if error is CancellationError {
            return .cancelled
        }
        if let posix = extractPOSIXError(from: error) {
            return mapPOSIX(posix, path: path)
        }
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain {
            return mapCocoaError(nsError, path: path)
        }
        return .network(description: nsError.localizedDescription)
    }

    /// Returns `true` when `error` indicates a dropped/stale SMB session that warrants reconnecting once.
    public static func isConnectionDropped(_ error: any Error) -> Bool {
        guard let posix = extractPOSIXError(from: error) else { return false }
        switch posix.code {
        case .ENOTCONN, .ECONNRESET, .EPIPE, .ECONNABORTED, .ESHUTDOWN, .ENETRESET:
            return true
        default:
            return false
        }
    }

    private static func extractPOSIXError(from error: any Error) -> POSIXError? {
        if let posix = error as? POSIXError {
            return posix
        }
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain,
           let code = POSIXErrorCode(rawValue: Int32(nsError.code)) {
            return POSIXError(code, userInfo: nsError.userInfo)
        }
        return nil
    }

    private static func mapPOSIX(_ error: POSIXError, path: String) -> CloudProviderError {
        switch error.code {
        case .EACCES, .EPERM, .EAUTH:
            return .unauthorized(provider: "SMB")
        case .ENOENT, .ENOTDIR:
            return .notFound(path: path)
        case .ETIMEDOUT:
            return .timedOut
        case .ECANCELED:
            return .cancelled
        case .EOPNOTSUPP, .ENOTSUP, .EINVAL:
            return .unsupportedOperation(description: error.localizedDescription)
        default:
            return .network(description: error.localizedDescription)
        }
    }

    private static func mapCocoaError(_ error: NSError, path: String) -> CloudProviderError {
        switch error.code {
        case NSFileNoSuchFileError, NSFileReadNoSuchFileError:
            return .notFound(path: path)
        case NSFileReadNoPermissionError, NSFileWriteNoPermissionError:
            return .unauthorized(provider: "SMB")
        case NSUserCancelledError:
            return .cancelled
        default:
            return .network(description: error.localizedDescription)
        }
    }
}
