import Foundation
import PanMusicCore
import XCTest
@testable import PanMusicCloud

final class WiFiUploadServerTests: XCTestCase {
    private func makeTempDirectory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-wifi-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private struct MultipartFileSpec {
        let filename: String
        let contentType: String
        let data: Data
    }

    private func buildMultipartBody(boundary: String, files: [MultipartFileSpec]) -> Data {
        var body = Data()
        for file in files {
            body.append(Data("--\(boundary)\r\n".utf8))
            let disposition = "Content-Disposition: form-data; name=\"file\"; filename=\"\(file.filename)\"\r\n"
            body.append(Data(disposition.utf8))
            body.append(Data("Content-Type: \(file.contentType)\r\n\r\n".utf8))
            body.append(file.data)
            body.append(Data("\r\n".utf8))
        }
        body.append(Data("--\(boundary)--\r\n".utf8))
        return body
    }

    // MARK: - Parser unit tests

    func testMultipartParserExtractsBinaryFilesAndSanitizesPaths() throws {
        XCTAssertEqual(
            MultipartFormParser.extractBoundary(from: "multipart/form-data; boundary=\"---abc123\""),
            "---abc123"
        )
        XCTAssertEqual(
            MultipartFormParser.sanitizeFilename("../../evil/中文歌曲.flac"),
            "中文歌曲.flac"
        )

        let binary = Data([0x00, 0x01, 0x0D, 0x0A, 0xFF, 0xFE, 0x42])
        let boundary = "PanMusicBoundary99"
        let body = buildMultipartBody(boundary: boundary, files: [
            MultipartFileSpec(filename: "夜曲.flac", contentType: "audio/flac", data: binary),
            MultipartFileSpec(filename: "track2.mp3", contentType: "audio/mpeg", data: Data("MP3".utf8)),
        ])

        let parsed = try MultipartFormParser.parseMultipartFiles(body: body, boundary: boundary)
        XCTAssertEqual(parsed.count, 2)
        XCTAssertEqual(parsed[0].filename, "夜曲.flac")
        XCTAssertEqual(parsed[0].data, binary)
        XCTAssertEqual(parsed[1].filename, "track2.mp3")
        XCTAssertEqual(parsed[1].data, Data("MP3".utf8))
    }

    // MARK: - End-to-end loopback HTTP server tests

    func testServerServesWebPageAndHandlesMultipartUploadWithLibraryIngestion() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let repository = MockLibraryRepository()
        let server = WiFiUploadServer(
            uploadDirectory: dir,
            repository: repository,
            port: 0,
            loopbackOnly: true
        )
        let baseURL = try await server.start()
        defer { Task { await server.stop() } }

        // 1. GET / serves drag-and-drop HTML page.
        let (htmlData, htmlResp) = try await URLSession.shared.data(from: baseURL)
        let httpHTML = try XCTUnwrap(htmlResp as? HTTPURLResponse)
        XCTAssertEqual(httpHTML.statusCode, 200)
        XCTAssertTrue(String(data: htmlData, encoding: .utf8)?.contains("PanMusic Wi-Fi") == true)

        // 2. Subscribe to live upload stream and upload a FLAC file via multipart/form-data.
        let stream = await server.uploadsStream()
        let streamTask = Task<WiFiUploadRecord?, Never> {
            for await record in stream { return record }
            return nil
        }

        let audioBytes = Data("fLaC-MOCK-AUDIO-BYTES".utf8)
        let boundary = "BoundaryTest123"
        var uploadReq = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        uploadReq.httpMethod = "POST"
        uploadReq.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        uploadReq.httpBody = buildMultipartBody(boundary: boundary, files: [
            MultipartFileSpec(filename: "夜曲.flac", contentType: "audio/flac", data: audioBytes),
        ])

        let (uploadData, uploadResp) = try await URLSession.shared.data(for: uploadReq)
        let httpUpload = try XCTUnwrap(uploadResp as? HTTPURLResponse)
        XCTAssertEqual(httpUpload.statusCode, 200)

        let uploadedRecords = try JSONDecoder().decode([WiFiUploadRecord].self, from: uploadData)
        XCTAssertEqual(uploadedRecords.count, 1)
        XCTAssertEqual(uploadedRecords[0].fileName, "夜曲.flac")
        XCTAssertNotNil(uploadedRecords[0].trackID)
        XCTAssertEqual(try Data(contentsOf: uploadedRecords[0].savedURL), audioBytes)

        let streamedRecord = await streamTask.value
        XCTAssertEqual(streamedRecord?.fileName, "夜曲.flac")

        // 3. Verify automatic ingestion into LibraryRepositoryProtocol.
        let tracks = try await repository.allTracks()
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0].title, "夜曲")
        XCTAssertEqual(tracks[0].quality?.format, .flac)
        XCTAssertEqual(tracks[0].filePath, uploadedRecords[0].savedURL.path)

        // 4. GET /api/files returns the uploaded file.
        let (listData, _) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("api/files"))
        let listed = try JSONDecoder().decode([WiFiUploadRecord].self, from: listData)
        XCTAssertEqual(listed.map(\.fileName), ["夜曲.flac"])
    }

    func testDuplicateFilenameDeduplicationAndRawHeaderUpload() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = WiFiUploadServer(uploadDirectory: dir, loopbackOnly: true)
        let baseURL = try await server.start()
        defer { Task { await server.stop() } }

        for index in 0..<2 {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
            req.httpMethod = "POST"
            req.setValue("sample.mp3", forHTTPHeaderField: "X-File-Name")
            req.httpBody = Data("PAYLOAD-\(index)".utf8)
            let (_, resp) = try await URLSession.shared.data(for: req)
            XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 200)
        }

        let records = await server.uploadedRecords()
        XCTAssertEqual(Set(records.map(\.fileName)), Set(["sample.mp3", "sample (1).mp3"]))
    }

    func testUnsupportedFormatAndPayloadLimitReturnExpectedHTTPStatuses() async throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let server = WiFiUploadServer(
            uploadDirectory: dir,
            loopbackOnly: true,
            maxUploadBytes: 32
        )
        let baseURL = try await server.start()
        defer { Task { await server.stop() } }

        // Non-audio extension -> 415 Unsupported Media Type.
        var badFormat = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        badFormat.httpMethod = "POST"
        badFormat.setValue("notes.txt", forHTTPHeaderField: "X-File-Name")
        badFormat.httpBody = Data("hello".utf8)
        let (_, badResp) = try await URLSession.shared.data(for: badFormat)
        XCTAssertEqual((badResp as? HTTPURLResponse)?.statusCode, 415)

        // Oversized payload -> 413 Payload Too Large.
        var tooBig = URLRequest(url: baseURL.appendingPathComponent("api/upload"))
        tooBig.httpMethod = "POST"
        tooBig.setValue("big.mp3", forHTTPHeaderField: "X-File-Name")
        tooBig.httpBody = Data(repeating: 0xAA, count: 64)
        let (_, bigResp) = try await URLSession.shared.data(for: tooBig)
        XCTAssertEqual((bigResp as? HTTPURLResponse)?.statusCode, 413)

        // Unknown route -> 404 Not Found.
        let (_, missingResp) = try await URLSession.shared.data(from: baseURL.appendingPathComponent("nope"))
        XCTAssertEqual((missingResp as? HTTPURLResponse)?.statusCode, 404)
    }
}
