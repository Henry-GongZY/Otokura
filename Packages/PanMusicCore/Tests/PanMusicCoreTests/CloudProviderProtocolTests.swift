import XCTest
@testable import PanMusicCore

final class CloudProviderProtocolTests: XCTestCase {
    private func makeAccount() -> CloudAccount {
        CloudAccount(providerType: .webDAV, displayName: "Mock NAS")
    }

    func testFetchBytesFullAndPartial() async throws {
        let payload = Data((0..<4096).map { UInt8($0 % 251) })
        let provider = InMemoryCloudProvider(account: makeAccount(), content: ["/a.mp3": payload])

        let full = try await provider.fetchBytes(at: "/a.mp3", byteRange: nil)
        XCTAssertEqual(full, payload)

        let middle = try await provider.fetchBytes(at: "/a.mp3", byteRange: 100..<200)
        XCTAssertEqual(middle, payload.subdata(in: 100..<200))
        XCTAssertEqual(middle.count, 100)

        let tail = try await provider.fetchBytes(at: "/a.mp3", byteRange: 4000..<4096)
        XCTAssertEqual(tail, payload.subdata(in: 4000..<4096))
    }

    func testFetchBytesOutOfRangeThrows() async throws {
        let provider = InMemoryCloudProvider(
            account: makeAccount(), content: ["/a.mp3": Data(repeating: 0, count: 16)])
        do {
            _ = try await provider.fetchBytes(at: "/a.mp3", byteRange: 0..<32)
            XCTFail("Expected rangeNotSatisfiable")
        } catch let error as CloudProviderError {
            guard case .rangeNotSatisfiable(let path, let size) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, "/a.mp3")
            XCTAssertEqual(size, 16)
        }
    }

    func testFetchBytesNotFoundThrows() async throws {
        let provider = InMemoryCloudProvider(account: makeAccount(), content: [:])
        do {
            _ = try await provider.fetchBytes(at: "/missing.mp3", byteRange: nil)
            XCTFail("Expected notFound")
        } catch let error as CloudProviderError {
            guard case .notFound(let path) = error else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(path, "/missing.mp3")
        }
    }

    func testListDirectoryReturnsDirectChildren() async throws {
        let payload = Data(repeating: 1, count: 8)
        let provider = InMemoryCloudProvider(
            account: makeAccount(),
            content: [
                "/root/a.mp3": payload,
                "/root/b.flac": payload,
                "/root/nested/c.mp3": payload,
                "/other/d.mp3": payload,
            ])

        let items = try await provider.listDirectory(at: "/root")
        XCTAssertEqual(items.map { $0.path }, ["/root/a.mp3", "/root/b.flac"])
        XCTAssertEqual(items.first?.name, "a.mp3")
        XCTAssertEqual(items.first?.fileSizeBytes, 8)
    }

    func testDefaultDownloadFileAssemblesChunks() async throws {
        let payload = Data((0..<600_000).map { UInt8(($0 * 7) % 256) })
        let provider = InMemoryCloudProvider(account: makeAccount(), content: ["/big.mp3": payload])

        let directoryURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let destination = directoryURL.appendingPathComponent("big.mp3")
        try await provider.downloadFile(at: "/big.mp3", to: destination)

        let written = try Data(contentsOf: destination)
        XCTAssertEqual(written, payload)
    }

    func testDefaultDownloadFileHandlesEmptyContent() async throws {
        let provider = InMemoryCloudProvider(account: makeAccount(), content: ["/empty.mp3": Data()])
        let directoryURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let destination = directoryURL.appendingPathComponent("empty.mp3")
        try await provider.downloadFile(at: "/empty.mp3", to: destination)

        let written = try Data(contentsOf: destination)
        XCTAssertTrue(written.isEmpty)
    }

    func testDefaultDownloadFileNotFoundThrows() async throws {
        let provider = InMemoryCloudProvider(account: makeAccount(), content: [:])
        let destination = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nope.mp3")
        do {
            try await provider.downloadFile(at: "/nope.mp3", to: destination)
            XCTFail("Expected notFound")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }
}
