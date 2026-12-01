import Foundation
import Observation
import PanMusicCore
import PanMusicAudio
import PanMusicLibrary
import PanMusicCloud

/// View model for the Cloud tab: account mounting, WebDAV setup, remote file
/// browsing with breadcrumbs, and the offline download queue.
@MainActor
@Observable
public final class CloudBrowserViewModel {
    private let appModel: AppModel
    private let keychain: KeychainStore

    public private(set) var accounts: [CloudAccount] = []
    public private(set) var selectedAccount: CloudAccount?
    public private(set) var breadcrumbs: [String] = []
    public private(set) var items: [CloudItem] = []
    public private(set) var downloadTasks: [DownloadTask] = []
    public private(set) var isLoading = false
    public private(set) var statusMessage: String?

    // MARK: - WebDAV form fields

    public var webDAVName = ""
    public var webDAVServerURL = ""
    public var webDAVUsername = ""
    public var webDAVPassword = ""

    private var progressConsumer: Task<Void, Never>?

    public init(appModel: AppModel, keychain: KeychainStore = KeychainStore(service: "com.panmusic.ios")) {
        self.appModel = appModel
        self.keychain = keychain
        progressConsumer = Task { [weak self] in
            guard let self else { return }
            let stream = await self.appModel.downloadManager.progressStream()
            for await task in stream {
                await self.applyDownloadUpdate(task)
            }
        }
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

    // MARK: - Accounts

    /// Loads mounted accounts and opens the first one.
    public func loadAccounts() async {
        accounts = (try? await appModel.repository.cloudAccounts()) ?? []
        if let selected = selectedAccount {
            selectedAccount = accounts.first { $0.id == selected.id }
        } else {
            selectedAccount = accounts.first
        }
        if let account = selectedAccount {
            await openRoot(of: account)
        }
    }

    /// Persists + tests a WebDAV mount and selects it.
    @discardableResult
    public func addWebDAVAccount() async -> Bool {
        let name = webDAVName.trimmingCharacters(in: .whitespaces)
        let serverURL = webDAVServerURL.trimmingCharacters(in: .whitespaces)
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
            trustSelfSigned: false)
        let provider = WebDAVProvider(account: account, configuration: configuration)

        do {
            try await provider.testConnection()
        } catch {
            statusMessage = "连接失败：\(error)"
            return false
        }
        try? await keychain.save(webDAVPassword, accountID: account.id, field: .password)
        try? await appModel.repository.upsert(cloudAccount: account)
        appModel.mount(provider: provider)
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
        await loadAccounts()
    }

    // MARK: - Browsing

    private func provider(for account: CloudAccount) -> (any CloudProviderProtocol)? {
        appModel.mountedProviders[account.id]
    }

    private func openRoot(of account: CloudAccount) async {
        guard let provider = provider(for: account) else {
            items = []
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
            statusMessage = "浏览失败：\(error)"
        }
    }

    /// Descends into a directory item.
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
            statusMessage = "下载失败：\(error)"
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
