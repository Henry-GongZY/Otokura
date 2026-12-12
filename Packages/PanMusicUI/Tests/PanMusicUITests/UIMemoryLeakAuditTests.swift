import Foundation
import PanMusicAudio
import PanMusicCloud
import PanMusicCore
import PanMusicLibrary
import XCTest
@testable import PanMusicUI

@MainActor
final class UIMemoryLeakAuditTests: XCTestCase {
    func testAppModelAndViewModelsDeallocateWithoutRetainCycles() async throws {
        let uploadDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ui-leak-wifi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: uploadDir) }

        weak var weakAppModel: AppModel?
        weak var weakLibraryVM: LibraryViewModel?
        weak var weakCloudVM: CloudBrowserViewModel?
        weak var weakPlaylistsVM: PlaylistsViewModel?
        weak var weakNowPlayingVM: NowPlayingViewModel?
        weak var weakSettingsVM: SettingsViewModel?
        weak var weakWiFiVM: WiFiTransferViewModel?

        try await {
            let appModel = try AppModelFactory.makeInMemory()
            weakAppModel = appModel

            let libraryVM = LibraryViewModel(appModel: appModel)
            let cloudVM = CloudBrowserViewModel(
                appModel: appModel,
                keychain: KeychainStore(storage: InMemoryKeychainStorage())
            )
            let playlistsVM = PlaylistsViewModel(appModel: appModel)
            let nowPlayingVM = NowPlayingViewModel(appModel: appModel)
            let settingsVM = SettingsViewModel(appModel: appModel)
            let wifiServer = WiFiUploadServer(
                uploadDirectory: uploadDir,
                repository: appModel.repository,
                loopbackOnly: true
            )
            let wifiVM = WiFiTransferViewModel(server: wifiServer)

            weakLibraryVM = libraryVM
            weakCloudVM = cloudVM
            weakPlaylistsVM = playlistsVM
            weakNowPlayingVM = nowPlayingVM
            weakSettingsVM = settingsVM
            weakWiFiVM = wifiVM

            await libraryVM.loadLibrary()
            await cloudVM.loadAccounts()
            await playlistsVM.loadPlaylists()
            await nowPlayingVM.refreshForCurrentTrack()
            await settingsVM.refreshStorageStats()
            await wifiVM.startServer()
            await wifiVM.stopServer()
            await appModel.proxy.stop()
        }()

        for _ in 0..<30 where weakAppModel != nil
            || weakCloudVM != nil
            || weakWiFiVM != nil
            || weakLibraryVM != nil {
            try? await Task.sleep(for: .milliseconds(20))
        }

        XCTAssertNil(weakLibraryVM, "LibraryViewModel leaked")
        XCTAssertNil(weakCloudVM, "CloudBrowserViewModel leaked")
        XCTAssertNil(weakPlaylistsVM, "PlaylistsViewModel leaked")
        XCTAssertNil(weakNowPlayingVM, "NowPlayingViewModel leaked")
        XCTAssertNil(weakSettingsVM, "SettingsViewModel leaked")
        XCTAssertNil(weakWiFiVM, "WiFiTransferViewModel leaked")
        XCTAssertNil(weakAppModel, "AppModel leaked")
    }
}
