import XCTest
import PanMusicCore
@testable import PanMusicAudio

final class LocalStreamingProxyTests: XCTestCase {
    private var cacheDirectory: URL!
    private var cache: ChunkCacheManager!
    private var proxy: LocalStreamingProxy!
    private var provider: FileBackedProvider!

    override func setUpWithError() throws {
        cacheDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("proxy-chunks-\(UUID().uuidString)", isDirectory: true)
        cache = ChunkCacheManager(directory: cacheDirectory)
        proxy = LocalStreamingProxy(cache: cache)
        provider = FileBackedProvider(files: [:])
    }

    override func tearDown() async throws {
        await proxy.stop()
    }

    private func makePayload(_ count: Int) -> Data {
        Data((0..<count).map { UInt8($0 % 253) })
    }

    private func startAndRegister(path: String, payload: Data) async throws -> URL {
        try await proxy.start()
        provider.setData(payload, for: path)
        return try await proxy.register(provider: provider, remotePath: path)
    }

    private func performGET(url: URL, rangeHeader: String?) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        if let rangeHeader {
            request.setValue(rangeHeader, forHTTPHeaderField: "Range")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        return (data, http)
    }

    func testStartBindsLoopbackPort() async throws {
        try await proxy.start()
        let port = await proxy.port
        XCTAssertGreaterThan(port, 0)
    }

    func testRangeRequestReturns206WithSlice() async throws {
        let payload = makePayload(2048)
        let url = try await startAndRegister(path: "/dav/song.mp3", payload: payload)

        let (data, response) = try await performGET(url: url, rangeHeader: "bytes=100-199")
        XCTAssertEqual(response.statusCode, 206)
        XCTAssertEqual(data, payload.subdata(in: 100..<200))
        let contentRange = try XCTUnwrap(response.value(forHTTPHeaderField: "Content-Range"))
        XCTAssertEqual(contentRange, "bytes 100-199/2048")
        XCTAssertEqual(response.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
    }

    func testOpenEndedRangeRunsToFileEnd() async throws {
        let payload = makePayload(1000)
        let url = try await startAndRegister(path: "/dav/song.mp3", payload: payload)

        let (data, response) = try await performGET(url: url, rangeHeader: "bytes=900-")
        XCTAssertEqual(response.statusCode, 206)
        XCTAssertEqual(data, payload.subdata(in: 900..<1000))
    }

    func testRequestWithoutRangeReturnsFullBody() async throws {
        let payload = makePayload(600)
        let url = try await startAndRegister(path: "/dav/song.mp3", payload: payload)

        let (data, response) = try await performGET(url: url, rangeHeader: nil)
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(data, payload)
    }

    func testSecondRangeRequestHitsCache() async throws {
        let payload = makePayload(ChunkCacheManager.chunkSizeBytes + 128)
        let url = try await startAndRegister(path: "/dav/big.flac", payload: payload)

        _ = try await performGET(url: url, rangeHeader: "bytes=0-1023")
        let firstFetchCount = await provider.fetchCount
        XCTAssertGreaterThan(firstFetchCount, 0, "First request must fetch from provider")

        _ = try await performGET(url: url, rangeHeader: "bytes=0-1023")
        let secondFetchCount = await provider.fetchCount
        XCTAssertEqual(secondFetchCount, firstFetchCount, "Second identical request must hit the cache")

        let cached = await cache.cachedChunk(
            fileHash: ChunkCacheManager.fileHash(for: "/dav/big.flac"),
            index: 0)
        XCTAssertNotNil(cached)
    }

    func testUnknownTokenReturns404() async throws {
        try await proxy.start()
        let port = await proxy.port
        let url = try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/ghost-token"))
        do {
            let (_, response) = try await performGET(url: url, rangeHeader: nil)
            XCTAssertEqual(response.statusCode, 404)
        } catch {
            XCTFail("404 response expected, got transport error: \(error)")
        }
    }

    func testHeadRequestReturnsMetadataOnly() async throws {
        let payload = makePayload(512)
        let url = try await startAndRegister(path: "/dav/h.mp3", payload: payload)

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        let (_, response) = try await URLSession.shared.data(for: request)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        let contentLength = try XCTUnwrap(http.value(forHTTPHeaderField: "Content-Length"))
        XCTAssertEqual(contentLength, "512")
        XCTAssertEqual(http.value(forHTTPHeaderField: "Accept-Ranges"), "bytes")
    }

    func testUnregisterStopsServing() async throws {
        let payload = makePayload(64)
        let url = try await startAndRegister(path: "/dav/gone.mp3", payload: payload)
        let token = url.lastPathComponent
        await proxy.unregister(token: token)

        let (_, response) = try await performGET(url: url, rangeHeader: nil)
        XCTAssertEqual(response.statusCode, 404)
    }

    func testMultiChunkAssemblySpansChunks() async throws {
        let chunkSize = ChunkCacheManager.chunkSizeBytes
        let payload = makePayload(chunkSize * 2 + 50)
        let url = try await startAndRegister(path: "/dav/large.wav", payload: payload)

        let start = chunkSize - 100
        let end = chunkSize + 100
        let (data, response) = try await performGET(url: url, rangeHeader: "bytes=\(start)-\(end)")
        XCTAssertEqual(response.statusCode, 206)
        XCTAssertEqual(data, payload.subdata(in: start..<(end + 1)))
        XCTAssertEqual(data.count, 201)
    }
}
