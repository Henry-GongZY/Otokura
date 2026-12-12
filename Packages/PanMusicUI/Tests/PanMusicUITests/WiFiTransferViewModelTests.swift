import Foundation
import PanMusicCloud
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicUI

@MainActor
final class WiFiTransferViewModelTests: XCTestCase {
    func testStartUploadLiveUpdateAndStopLifecycle() async throws {
        let uploadDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("panmusic-wifi-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: uploadDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: uploadDir) }

        let database = try LibraryDatabase(inMemory: true)
        let repository = GRDBLibraryRepository(database: database)
        let server = WiFiUploadServer(
            uploadDirectory: uploadDir,
            repository: repository,
            port: 0,
            loopbackOnly: true
        )
        let viewModel = WiFiTransferViewModel(server: server)

        await viewModel.startServer()
        XCTAssertTrue(viewModel.isRunning)
        let url = try XCTUnwrap(viewModel.serverURL)

        var request = URLRequest(url: url.appendingPathComponent("api/upload"))
        request.httpMethod = "POST"
        request.setValue("demo.flac", forHTTPHeaderField: "X-File-Name")
        request.httpBody = Data("MOCK-FLAC".utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)

        // Wait briefly for the AsyncStream delivery onto @MainActor.
        for _ in 0..<20 where viewModel.uploadedFiles.isEmpty {
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(viewModel.uploadedFiles.map(\.fileName), ["demo.flac"])
        XCTAssertNotNil(viewModel.uploadedFiles.first?.trackID)

        let tracks = try await repository.allTracks()
        XCTAssertEqual(tracks.count, 1)
        XCTAssertEqual(tracks[0].title, "demo")

        await viewModel.stopServer()
        XCTAssertFalse(viewModel.isRunning)
        XCTAssertNil(viewModel.serverURL)
    }
}
