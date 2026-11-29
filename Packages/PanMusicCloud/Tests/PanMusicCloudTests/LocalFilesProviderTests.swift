import XCTest
import PanMusicCore
@testable import PanMusicCloud

final class LocalFilesProviderTests: XCTestCase {
    private struct Context {
        let rootURL: URL
        let provider: LocalFilesProvider

        static func make() throws -> Context {
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("local-provider-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let store = DirectoryBookmarkStore(fileURL: root.appendingPathComponent("bookmarks.json"))
            return Context(
                rootURL: root,
                provider: LocalFilesProvider(baseURL: root, bookmarkStore: store))
        }

        func write(_ content: String, to relativePath: String) throws -> URL {
            let url = rootURL.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try content.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
    }

    func testScanAudioFilesFiltersNonAudio() throws {
        let context = try Context.make()
        try context.write("mp3", to: "song.mp3")
        try context.write("flac", to: "Music/album/track.flac")
        try context.write("m4a", to: "Music/track.m4a")
        try context.write("text", to: "notes.txt")
        try context.write("data", to: "Music/art.png")

        let files = try LocalFilesProvider.scanAudioFiles(rootURL: context.rootURL)
        XCTAssertEqual(files.map { $0.lastPathComponent }, ["song.mp3", "track.flac", "track.m4a"])
    }

    func testListDirectoryReturnsRelativePathsAndTypes() async throws {
        let context = try Context.make()
        try context.write("mp3", to: "a.mp3")
        try FileManager.default.createDirectory(
            at: context.rootURL.appendingPathComponent("Folder"),
            withIntermediateDirectories: true)

        let items = try await context.provider.listDirectory(at: "/")
        XCTAssertEqual(items.map { $0.name }, ["Folder", "a.mp3"])
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertFalse(items[1].isDirectory)
        XCTAssertEqual(items[1].path, "/a.mp3")
        XCTAssertEqual(items[1].fileExtension, "mp3")

        let nested = try await context.provider.listDirectory(at: "/Folder")
        XCTAssertTrue(nested.isEmpty)
    }

    func testFetchBytesFullAndRanges() async throws {
        let context = try Context.make()
        try context.write("0123456789", to: "b.mp3")
        let provider = context.provider

        let full = try await provider.fetchBytes(at: "/b.mp3", byteRange: nil)
        XCTAssertEqual(full, Data("0123456789".utf8))

        let partial = try await provider.fetchBytes(at: "/b.mp3", byteRange: 4..<7)
        XCTAssertEqual(partial, Data("456".utf8))

        do {
            _ = try await provider.fetchBytes(at: "/b.mp3", byteRange: 0..<99)
            XCTFail("Expected rangeNotSatisfiable")
        } catch let error as CloudProviderError {
            guard case .rangeNotSatisfiable = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testMissingFilesAndPathTraversalRejected() async throws {
        let context = try Context.make()
        let provider = context.provider

        do {
            _ = try await provider.fileInfo(at: "/missing.mp3")
            XCTFail("Expected notFound")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }

        do {
            _ = try await provider.fetchBytes(at: "/../../etc/passwd", byteRange: nil)
            XCTFail("Expected traversal rejection")
        } catch let error as CloudProviderError {
            guard case .unsupportedOperation = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testDownloadCopiesFile() async throws {
        let context = try Context.make()
        try context.write("audio-bytes", to: "c.mp3")
        let destination = context.rootURL.appendingPathComponent("Downloads/c.mp3")

        try await context.provider.downloadFile(at: "/c.mp3", to: destination)

        let copied = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertEqual(copied, "audio-bytes")
    }

    func testCreateMoveDeleteLifecycle() async throws {
        let context = try Context.make()
        try context.write("content", to: "d.mp3")
        let provider = context.provider

        try await provider.createDirectory(at: "/NewFolder")
        try await provider.moveItem(from: "/d.mp3", to: "/NewFolder/e.mp3")

        let moved = try await provider.fetchBytes(at: "/NewFolder/e.mp3", byteRange: nil)
        XCTAssertEqual(moved, Data("content".utf8))

        try await provider.deleteItem(at: "/NewFolder")
        do {
            _ = try await provider.listDirectory(at: "/NewFolder")
            XCTFail("Expected notFound after delete")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testBookmarkRoundTrip() async throws {
        let context = try Context.make()
        let folder = context.rootURL.appendingPathComponent("Picked")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let provider = context.provider

        let resolved = try await provider.addBookmark(name: "Picked Music", for: folder)
        XCTAssertEqual(resolved.standardizedFileURL.path, folder.standardizedFileURL.path)

        let again = try await provider.resolveBookmark(name: "Picked Music")
        XCTAssertEqual(again.standardizedFileURL.path, folder.standardizedFileURL.path)

        try await provider.removeBookmark(name: "Picked Music")
        do {
            _ = try await provider.resolveBookmark(name: "Picked Music")
            XCTFail("Expected notFound after removal")
        } catch let error as CloudProviderError {
            guard case .notFound = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
    }

    func testFileReportedSizesAreCorrect() async throws {
        let context = try Context.make()
        try context.write("12345", to: "f.mp3")
        let info = try await context.provider.fileInfo(at: "/f.mp3")
        XCTAssertEqual(info.sizeBytes, 5)
        XCTAssertTrue(info.supportsByteRanges)
        XCTAssertNotNil(info.modificationDate)
    }

    func testConnectionSucceedsForExistingRoot() async throws {
        let context = try Context.make()
        try await context.provider.testConnection()
    }
}
