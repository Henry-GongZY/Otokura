import XCTest
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud
@testable import PanMusicUI

@MainActor
final class CloudBrowserViewModelTests: XCTestCase {
    private var appModel: AppModel!
    private var viewModel: CloudBrowserViewModel!
    private var provider: LocalFilesProvider!
    private var rootURL: URL!

    override func setUp() async throws {
        appModel = try AppModelFactory.makeInMemory()
        let keychain = KeychainStore(storage: InMemoryKeychainStorage())
        viewModel = CloudBrowserViewModel(appModel: appModel, keychain: keychain)

        rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("cloud-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        try Data("root-audio".utf8).write(to: rootURL.appendingPathComponent("song.mp3"))
        let albumDir = rootURL.appendingPathComponent("Album")
        try FileManager.default.createDirectory(at: albumDir, withIntermediateDirectories: true)
        try Data("nested".utf8).write(to: rootURL.appendingPathComponent("Album/track.flac"))

        provider = LocalFilesProvider(
            account: CloudAccount(providerType: .localFiles, displayName: "Local Test"),
            baseURL: rootURL)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: rootURL)
    }

    func testMountAndBrowseRoot() async throws {
        await viewModel.mount(provider: provider, account: provider.account)

        XCTAssertEqual(viewModel.accounts.count, 1)
        XCTAssertEqual(viewModel.items.map { $0.name }, ["Album", "song.mp3"])
        XCTAssertTrue(viewModel.items[0].isDirectory)
        XCTAssertFalse(viewModel.items[1].isDirectory)
    }

    func testBreadcrumbNavigationAndBack() async throws {
        await viewModel.mount(provider: provider, account: provider.account)

        let album = try XCTUnwrap(viewModel.items.first { $0.name == "Album" })
        await viewModel.open(album)
        XCTAssertEqual(viewModel.breadcrumbs, ["/Album"])
        XCTAssertEqual(viewModel.items.map { $0.name }, ["track.flac"])

        await viewModel.navigateBack()
        XCTAssertEqual(viewModel.breadcrumbs, [])
        XCTAssertEqual(viewModel.items.count, 2)
    }

    func testDownloadEnqueuesTaskAndCompletes() async throws {
        await viewModel.mount(provider: provider, account: provider.account)

        let song = try XCTUnwrap(viewModel.items.first { $0.name == "song.mp3" })
        await viewModel.download(song)

        let completed = await waitUntil(timeout: 5) {
            await self.viewModel.downloadTasks.first?.state == .completed
        }
        XCTAssertTrue(completed, "Small local download must complete")
        let task = try XCTUnwrap(viewModel.downloadTasks.first)
        XCTAssertNotNil(task.destinationFilePath)
    }

    func testDownloadAllSkipsDirectories() async throws {
        await viewModel.mount(provider: provider, account: provider.account)

        await viewModel.downloadAll(viewModel.items)
        let finished = await waitUntil(timeout: 5) {
            let tasks = await self.viewModel.downloadTasks
            return tasks.count == 1 && tasks.allSatisfy { $0.state == .completed }
        }
        XCTAssertTrue(finished, "Only the audio file is downloaded, not directories")
    }

    func testRemoveFinishedTask() async throws {
        await viewModel.mount(provider: provider, account: provider.account)
        let song = try XCTUnwrap(viewModel.items.first { $0.name == "song.mp3" })
        await viewModel.download(song)
        _ = await waitUntil(timeout: 5) {
            await self.viewModel.downloadTasks.first?.state == .completed
        }

        let task = try XCTUnwrap(viewModel.downloadTasks.first)
        await viewModel.removeDownloadTask(task)
        XCTAssertTrue(viewModel.downloadTasks.isEmpty)
    }

    func testWebDAVFormValidation() async {
        viewModel.webDAVName = ""
        viewModel.webDAVServerURL = "not-a-url"
        let created = await viewModel.addWebDAVAccount()
        XCTAssertFalse(created)
        XCTAssertNotNil(viewModel.statusMessage)
    }

    private func waitUntil(
        timeout: TimeInterval,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await condition() { return true }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return await condition()
    }
}
