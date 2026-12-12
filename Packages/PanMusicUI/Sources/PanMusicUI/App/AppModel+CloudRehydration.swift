import Foundation
import PanMusicCloud
import PanMusicCore

public extension AppModel {
    /// Restores persisted cloud, SMB, WebDAV, and bookmarked local providers on launch.
    func rehydrateCloudProviders(
        keychain: KeychainStore = KeychainStore(service: "com.panmusic.ios"),
        oauthConnector: any CloudOAuthConnecting = DefaultCloudOAuthConnector(),
        smbBuilder: any SMBProviderBuilding = DefaultSMBProviderBuilder(),
        bookmarkStore: DirectoryBookmarkStore = CloudProviderFactory.defaultBookmarkStore()
    ) async {
        let savedAccounts = (try? await repository.cloudAccounts()) ?? []
        for account in savedAccounts where mountedProviders[account.id] == nil {
            if let restored = await CloudProviderFactory.restoreProvider(
                for: account,
                keychain: keychain,
                oauthConnector: oauthConnector,
                smbBuilder: smbBuilder,
                bookmarkStore: bookmarkStore) {
                mount(provider: restored)
            }
        }
    }
}
