import Foundation
import Observation
import OtokuraAudio
import OtokuraCloud
import OtokuraCore
import OtokuraLibrary

/// View model for the Cloud tab: multi-provider mounting (Google Drive, OneDrive,
/// Dropbox, SMB/NAS, WebDAV, Local), remote browsing, library scanning, and downloads.
@MainActor
@Observable
public final class CloudBrowserViewModel {
    let appModel: AppModel
    let keychain: KeychainStore
    let smbDiscovery: SMBBonjourDiscovery
    let oauthConnector: any CloudOAuthConnecting
    let smbBuilder: any SMBProviderBuilding
    let bookmarkStore: DirectoryBookmarkStore
    let userDefaults: UserDefaults
    let oauthConfig: OAuthBuiltInConfig

    public private(set) var accounts: [CloudAccount] = []
    public private(set) var selectedAccount: CloudAccount?
    public private(set) var breadcrumbs: [String] = []
    public private(set) var items: [CloudItem] = []
    public private(set) var downloadTasks: [DownloadTask] = []
    public private(set) var discoveredSMBServers: [DiscoveredSMBServer] = []
    public private(set) var isLoading = false
    public private(set) var isConnecting = false
    public private(set) var isScanningSMB = false
    public private(set) var isScanningLibrary = false
    public var statusMessage: String?

    // MARK: - WebDAV form fields

    public var webDAVName = ""
    public var webDAVServerURL = ""
    public var webDAVUsername = ""
    public var webDAVPassword = ""
    public var webDAVTrustSelfSigned = false

    // MARK: - SMB form fields

    public var smbName = ""
    public var smbHost = ""
    public var smbPort = ""
    public var smbShareName = ""
    public var smbUsername = ""
    public var smbPassword = ""
    public var smbRequireEncryption = false

    // MARK: - OAuth form fields

    public var oauthDisplayName = ""
    public var oauthClientID = ""
    public var oauthTenant = "common"
    public var oauthRedirectURI = CloudProviderFactory.defaultOAuthRedirectString
    public var oauthTokenEndpoint = ""

    nonisolated(unsafe) private var progressConsumer: Task<Void, Never>?
    nonisolated(unsafe) var smbDiscoveryTask: Task<Void, Never>?

    public init(
        appModel: AppModel,
        keychain: KeychainStore = KeychainStore(service: "com.otokura.ios"),
        smbDiscovery: SMBBonjourDiscovery = SMBBonjourDiscovery(),
        oauthConnector: any CloudOAuthConnecting = DefaultCloudOAuthConnector(),
        smbBuilder: any SMBProviderBuilding = DefaultSMBProviderBuilder(),
        bookmarkStore: DirectoryBookmarkStore = CloudProviderFactory.defaultBookmarkStore(),
        userDefaults: UserDefaults = .standard,
        oauthConfig: OAuthBuiltInConfig = .fromBundle()
    ) {
        self.appModel = appModel
        self.keychain = keychain
        self.smbDiscovery = smbDiscovery
        self.oauthConnector = oauthConnector
        self.smbBuilder = smbBuilder
        self.bookmarkStore = bookmarkStore
        self.userDefaults = userDefaults
        self.oauthConfig = oauthConfig

        let downloadManager = appModel.downloadManager
        progressConsumer = Task { [weak self] in
            let stream = await downloadManager.progressStream()
            for await task in stream {
                guard let self else { break }
                self.applyDownloadUpdate(task)
            }
        }
    }

    deinit {
        progressConsumer?.cancel()
        smbDiscoveryTask?.cancel()
    }

    @MainActor
    private func applyDownloadUpdate(_ task: DownloadTask) {
        guard let index = downloadTasks.firstIndex(where: { $0.id == task.id }) else {
            downloadTasks.insert(task, at: 0)
            return
        }
        downloadTasks[index] = task
    }

    var downloadManager: DownloadManager { appModel.downloadManager }

    func setSelectedAccount(_ account: CloudAccount?) {
        selectedAccount = account
    }

    func setConnecting(_ value: Bool) {
        isConnecting = value
    }

    func setScanningSMB(_ value: Bool) {
        isScanningSMB = value
    }

    func setScanningLibrary(_ value: Bool) {
        isScanningLibrary = value
    }

    func setDiscoveredSMBServers(_ servers: [DiscoveredSMBServer]) {
        discoveredSMBServers = servers
    }

    // MARK: - Accounts

    /// Loads persisted accounts, restores unmounted runtime providers, and opens the active one.
    public func loadAccounts() async {
        accounts = (try? await appModel.repository.cloudAccounts()) ?? []
        await rehydratePersistedAccounts()
        if let selected = selectedAccount {
            selectedAccount = accounts.first { $0.id == selected.id } ?? accounts.first
        } else {
            selectedAccount = accounts.first
        }
        if let account = selectedAccount {
            await openRoot(of: account)
        } else {
            breadcrumbs = []
            items = []
        }
    }

    /// Persists + tests a WebDAV mount and selects it.
    @discardableResult
    public func addWebDAVAccount() async -> Bool {
        let name = webDAVName.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverURL = webDAVServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let url = URL(string: serverURL), url.scheme != nil else {
            statusMessage = "名称或服务器地址无效"
            return false
        }
        let account = CloudAccount(
            providerType: .webDAV,
            displayName: name,
            serverURL: url,
            username: webDAVUsername)
        let configuration = WebDAVConfiguration(
            baseURL: url,
            username: webDAVUsername,
            password: webDAVPassword,
            authMethod: .basic,
            trustSelfSigned: webDAVTrustSelfSigned)
        let provider = WebDAVProvider(account: account, configuration: configuration)

        isConnecting = true
        defer { isConnecting = false }
        do {
            try await provider.testConnection()
        } catch {
            statusMessage = "连接失败：\(error.localizedDescription)"
            return false
        }
        try? keychain.save(webDAVPassword, accountID: account.id, field: .password)
        try? await appModel.repository.upsert(cloudAccount: account)
        appModel.mount(provider: provider)
        selectedAccount = account
        statusMessage = "已连接 \(name)"
        webDAVPassword = ""
        await loadAccounts()
        return true
    }

    /// Selects a mounted account and browses its root.
    public func selectAccount(_ account: CloudAccount) async {
        selectedAccount = account
        breadcrumbs = []
        await openRoot(of: account)
    }

    /// Mounts a provider directly (used by tests and local mounts).
    public func mount(provider: any CloudProviderProtocol, account: CloudAccount) async {
        try? await appModel.repository.upsert(cloudAccount: account)
        appModel.mount(provider: provider)
        selectedAccount = account
        await loadAccounts()
    }

    // MARK: - Browsing

    func provider(for account: CloudAccount) -> (any CloudProviderProtocol)? {
        appModel.mountedProviders[account.id]
    }

    func openRoot(of account: CloudAccount) async {
        guard let provider = provider(for: account) else {
            items = []
            statusMessage = "未能初始化存储提供方，请移除后重新挂载"
            return
        }
        breadcrumbs = []
        await browse(to: "/", using: provider)
    }

    private func browse(to path: String, using provider: any CloudProviderProtocol) async {
        isLoading = true
        defer { isLoading = false }
        do {
            items = try await provider.listDirectory(at: path)
            statusMessage = nil
        } catch {
            items = []
            statusMessage = "浏览失败：\(error.localizedDescription)"
        }
    }

    /// Descends into a directory item or downloads a file item.
    public func open(_ item: CloudItem) async {
        guard let account = selectedAccount, let provider = provider(for: account) else { return }
        guard item.isDirectory else {
            await download(item)
            return
        }
        breadcrumbs.append(item.path)
        await browse(to: item.path, using: provider)
    }

    /// Navigates back one level (or to the root).
    public func navigateBack() async {
        guard let account = selectedAccount, let provider = provider(for: account) else { return }
        if breadcrumbs.isEmpty {
            await browse(to: "/", using: provider)
            return
        }
        breadcrumbs.removeLast()
        let path = breadcrumbs.last ?? "/"
        await browse(to: path, using: provider)
    }

    /// Refreshes the current directory.
    public func refresh() async {
        guard let account = selectedAccount, let provider = provider(for: account) else { return }
        let path = breadcrumbs.last ?? "/"
        await browse(to: path, using: provider)
    }

    // MARK: - Downloads

    /// Enqueues an offline download for a remote audio file.
    public func download(_ item: CloudItem) async {
        guard let account = selectedAccount, let provider = provider(for: account) else { return }
        guard !item.isDirectory else { return }
        do {
            _ = try await downloadManager.enqueue(
                trackID: nil,
                cloudAccountID: account.id,
                provider: provider,
                remotePath: item.path,
                fileName: item.name)
            statusMessage = "已加入下载队列：\(item.name)"
        } catch {
            statusMessage = "下载失败：\(error.localizedDescription)"
        }
    }

    /// Enqueues downloads for multiple selected items (batch op).
    public func downloadAll(_ selectedItems: [CloudItem]) async {
        for item in selectedItems where !item.isDirectory {
            await download(item)
        }
    }

    /// Removes a finished/cancelled row from the queue page.
    public func removeDownloadTask(_ task: DownloadTask) async {
        await downloadManager.deleteTask(id: task.id)
        downloadTasks.removeAll { $0.id == task.id }
    }

    /// Latest snapshot of all persisted tasks.
    public func reloadDownloadTasks() async {
        downloadTasks = await downloadManager.allTasks()
    }
}
