import Foundation
@testable import PanMusicCore

/// Minimal in-memory cloud provider used to exercise the protocol contract
/// and the shared chunked download implementation without any network I/O.
struct InMemoryCloudProvider: CloudProviderProtocol {
    let account: CloudAccount
    let content: [String: Data]
    var supportsRanges = true

    func testConnection() async throws {}

    func listDirectory(at path: String) async throws -> [CloudItem] {
        let prefix = path.hasSuffix("/") ? path : path + "/"
        let children = content.keys
            .filter { $0.hasPrefix(prefix) && !$0.dropFirst(prefix.count).contains("/") }
            .sorted()
        return children.map { key in
            let data = content[key] ?? Data()
            let name = key.split(separator: "/").last.map(String.init) ?? key
            return CloudItem(
                id: key,
                accountID: account.id,
                name: name,
                path: key,
                isDirectory: false,
                fileSizeBytes: Int64(data.count),
                modifiedAt: nil,
                fileExtension: nil
            )
        }
    }

    func fileInfo(at path: String) async throws -> CloudFileInfo {
        guard let data = content[path] else { throw CloudProviderError.notFound(path: path) }
        return CloudFileInfo(
            path: path,
            sizeBytes: Int64(data.count),
            modificationDate: nil,
            supportsByteRanges: supportsRanges
        )
    }

    func fetchBytes(at path: String, byteRange: Range<Int64>?) async throws -> Data {
        guard let data = content[path] else { throw CloudProviderError.notFound(path: path) }
        guard let range = byteRange else { return data }
        let lower = range.lowerBound
        let upper = range.upperBound
        guard lower >= 0, upper <= Int64(data.count), lower <= upper else {
            throw CloudProviderError.rangeNotSatisfiable(path: path, sizeBytes: Int64(data.count))
        }
        return data.subdata(in: Int(lower)..<Int(upper))
    }

    func createDirectory(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "createDirectory not supported")
    }

    func deleteItem(at path: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "deleteItem not supported")
    }

    func moveItem(from sourcePath: String, to destinationPath: String) async throws {
        throw CloudProviderError.unsupportedOperation(description: "moveItem not supported")
    }
}
