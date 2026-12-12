import Darwin
import Foundation
import PanMusicCore

/// One audio file received through the embedded Wi-Fi upload server.
public struct WiFiUploadRecord: Identifiable, Hashable, Codable, Sendable {
    public var id: UUID
    public var fileName: String
    /// Local path where the uploaded audio file was stored.
    public var savedURL: URL
    public var fileSizeBytes: Int64
    /// Library track identifier when the file was automatically ingested.
    public var trackID: UUID?
    public var uploadedAt: Date

    public init(
        id: UUID = UUID(),
        fileName: String,
        savedURL: URL,
        fileSizeBytes: Int64,
        trackID: UUID? = nil,
        uploadedAt: Date = Date()
    ) {
        self.id = id
        self.fileName = fileName
        self.savedURL = savedURL
        self.fileSizeBytes = fileSizeBytes
        self.trackID = trackID
        self.uploadedAt = uploadedAt
    }
}

/// Errors raised by `WiFiUploadServer` and its HTTP parser.
public enum WiFiUploadError: Error, Hashable, Sendable {
    case listenerFailed(String)
    case invalidRequest(String)
    case unsupportedFormat(String)
    case payloadTooLarge(Int64)
}

/// Resolves the device's primary LAN IPv4 address (preferring Wi-Fi `en0`).
public enum WiFiNetworkAddressResolver {
    /// Returns the active LAN IPv4 address (e.g. `192.168.1.42`), or `127.0.0.1` if unavailable.
    public static func primaryLANIPv4() -> String {
        var addressList: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&addressList) == 0, let first = addressList else {
            return "127.0.0.1"
        }
        defer { freeifaddrs(addressList) }

        var preferredEn0: String?
        var fallbackLAN: String?

        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0

            if isUp, !isLoopback,
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let result = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostBuffer,
                    socklen_t(hostBuffer.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if result == 0 {
                    let address = hostBuffer.withUnsafeBufferPointer { ptr -> String in
                        guard let base = ptr.baseAddress else { return "" }
                        return String(cString: base)
                    }
                    if !address.isEmpty, !address.hasPrefix("169.254.") {
                        let name = String(cString: interface.ifa_name)
                        if name == "en0" {
                            preferredEn0 = address
                        } else if fallbackLAN == nil {
                            fallbackLAN = address
                        }
                    }
                }
            }
            cursor = interface.ifa_next
        }

        return preferredEn0 ?? fallbackLAN ?? "127.0.0.1"
    }
}
