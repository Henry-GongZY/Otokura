import Foundation
import PanMusicCloud
import PanMusicCore

extension CloudBrowserViewModel {
    private static func oauthClientDefaultsKey(for type: CloudProviderType) -> String {
        "panmusic.oauth.clientID.\(type.rawValue)"
    }

    /// Restores any persisted account missing from `appModel.mountedProviders`.
    func rehydratePersistedAccounts() async {
        await appModel.rehydrateCloudProviders(
            keychain: keychain,
            oauthConnector: oauthConnector,
            smbBuilder: smbBuilder,
            bookmarkStore: bookmarkStore)
    }

    // MARK: - OAuth (Google Drive / OneDrive / Dropbox)

    /// Prepares OAuth setup form defaults and previously saved client identifier.
    public func prepareOAuthForm(for providerType: CloudProviderType) {
        statusMessage = nil
        oauthDisplayName = providerType.displayTitle
        oauthClientID = userDefaults.string(forKey: Self.oauthClientDefaultsKey(for: providerType)) ?? ""
        oauthTenant = "common"
        oauthRedirectURI = CloudProviderFactory.defaultOAuthRedirectString
    }

    /// Executes OAuth2 PKCE login, verifies connectivity, and persists the cloud mount.
    @discardableResult
    public func addOAuthAccount(_ providerType: CloudProviderType) async -> Bool {
        guard let account = validatedOAuthAccount(for: providerType),
              let redirectURL = validatedRedirectURL() else {
            return false
        }
        let clientID = account.clientID ?? ""
        setConnecting(true)
        defer { setConnecting(false) }
        let request = OAuthMountRequest(account: account, redirectURI: redirectURL, tenant: oauthTenant)
        do {
            let provider = try await oauthConnector.connect(request: request, keychain: keychain)
            userDefaults.set(clientID, forKey: Self.oauthClientDefaultsKey(for: providerType))
            try? await appModel.repository.upsert(cloudAccount: account)
            appModel.mount(provider: provider)
            setSelectedAccount(account)
            statusMessage = "已连接 \(account.displayName)"
            await loadAccounts()
            return true
        } catch {
            statusMessage = "授权失败：\(error.localizedDescription)"
            return false
        }
    }

    private func validatedOAuthAccount(for providerType: CloudProviderType) -> CloudAccount? {
        guard CloudMountKind.cloudDrives.contains(where: { $0.providerType == providerType }) else {
            statusMessage = "不支持该 OAuth 网盘类型"
            return nil
        }
        let name = oauthDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let clientID = oauthClientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            statusMessage = "请输入显示名称"
            return nil
        }
        guard !clientID.isEmpty else {
            statusMessage = "请输入 OAuth Client ID（回调地址填写 \(CloudProviderFactory.defaultOAuthRedirectString)）"
            return nil
        }
        return CloudAccount(providerType: providerType, displayName: name, clientID: clientID)
    }

    private func validatedRedirectURL() -> URL? {
        let redirectString = oauthRedirectURI.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: redirectString), let scheme = url.scheme, !scheme.isEmpty else {
            statusMessage = "OAuth 回调 URI 无效，建议使用 \(CloudProviderFactory.defaultOAuthRedirectString)"
            return nil
        }
        return url
    }

    // MARK: - SMB / NAS + Bonjour

    /// Starts streaming Bonjour `_smb._tcp` LAN servers into `discoveredSMBServers`.
    public func startSMBDiscovery() {
        smbDiscoveryTask?.cancel()
        setScanningSMB(true)
        let discovery = smbDiscovery
        smbDiscoveryTask = Task { [weak self] in
            let stream = await discovery.startBrowsing()
            for await snapshot in stream {
                guard let self else { break }
                self.applyDiscoveredSMBServers(snapshot)
            }
        }
    }

    /// Stops active Bonjour discovery and cancels the consumer task.
    public func stopSMBDiscovery() async {
        smbDiscoveryTask?.cancel()
        smbDiscoveryTask = nil
        await smbDiscovery.stopBrowsing()
        setScanningSMB(false)
    }

    @MainActor
    private func applyDiscoveredSMBServers(_ servers: [DiscoveredSMBServer]) {
        setDiscoveredSMBServers(servers)
    }

    /// Resolves a Bonjour-discovered NAS endpoint and pre-fills the SMB form.
    public func selectDiscoveredSMB(_ server: DiscoveredSMBServer) async {
        let resolved = (try? await smbDiscovery.resolve(server)) ?? server
        if smbName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            smbName = resolved.name
        }
        if let host = resolved.host, !host.isEmpty {
            smbHost = host
        } else {
            smbHost = "\(resolved.name).local"
        }
        smbPort = resolved.port == 445 ? "" : String(resolved.port)
    }

    /// Persists + tests an SMB v2/v3 mount and selects it.
    @discardableResult
    public func addSMBAccount() async -> Bool {
        guard let configuration = validatedSMBConfiguration() else {
            return false
        }
        let name = smbName.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayName = name.isEmpty ? configuration.host : name
        let account = CloudAccount(
            providerType: .smb,
            displayName: displayName,
            serverURL: configuration.shareURL,
            username: configuration.username.isEmpty ? nil : configuration.username)

        setConnecting(true)
        defer { setConnecting(false) }
        do {
            let provider = try smbBuilder.makeProvider(account: account, configuration: configuration)
            try await provider.testConnection()
            if !configuration.password.isEmpty {
                try? keychain.save(configuration.password, accountID: account.id, field: .password)
            }
            try? await appModel.repository.upsert(cloudAccount: account)
            appModel.mount(provider: provider)
            setSelectedAccount(account)
            statusMessage = "已连接 \(displayName)"
            smbPassword = ""
            await loadAccounts()
            return true
        } catch {
            statusMessage = "SMB 连接失败：\(error.localizedDescription)"
            return false
        }
    }

    private func validatedSMBConfiguration() -> SMBConfiguration? {
        let host = smbHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else {
            statusMessage = "请输入 SMB 服务器主机名或 IP 地址"
            return nil
        }
        let portString = smbPort.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedPort: Int?
        if portString.isEmpty {
            parsedPort = nil
        } else if let value = Int(portString), (1...65_535).contains(value) {
            parsedPort = value
        } else {
            statusMessage = "端口号无效（需在 1-65535 之间）"
            return nil
        }
        return SMBConfiguration(
            host: host,
            port: parsedPort,
            shareName: smbShareName.trimmingCharacters(in: .whitespacesAndNewlines),
            username: smbUsername.trimmingCharacters(in: .whitespacesAndNewlines),
            password: smbPassword,
            requireEncryption: smbRequireEncryption)
    }

    // MARK: - Local folders & account actions

    /// Mounts the app's sandbox `Documents` directory for immediate local browsing.
    @discardableResult
    public func mountAppDocumentsFolder() async -> Bool {
        let docsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let account = CloudAccount(
            providerType: .localFiles,
            displayName: "本地文稿",
            serverURL: docsURL)
        let provider = LocalFilesProvider(account: account, baseURL: docsURL, bookmarkStore: bookmarkStore)
        await mount(provider: provider, account: account)
        statusMessage = "已挂载 App 文稿目录"
        return true
    }

    /// Mounts a user-selected directory (from Files picker) with a persisted security-scoped bookmark.
    @discardableResult
    public func mountLocalFolder(url: URL, customName: String? = nil) async -> Bool {
        let fallbackName = url.lastPathComponent.isEmpty ? "本地文件夹" : url.lastPathComponent
        let trimmed = customName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let displayName = trimmed.isEmpty ? fallbackName : trimmed
        let account = CloudAccount(
            providerType: .localFiles,
            displayName: displayName,
            serverURL: url)
        let helper = LocalFilesProvider(account: account, baseURL: url, bookmarkStore: bookmarkStore)
        let resolvedURL = (try? await helper.addBookmark(name: account.id.uuidString, for: url)) ?? url
        let provider = LocalFilesProvider(account: account, baseURL: resolvedURL, bookmarkStore: bookmarkStore)
        await mount(provider: provider, account: account)
        statusMessage = "已挂载 \(displayName)"
        return true
    }

    /// Scans audio files from the selected account into the local music library.
    @discardableResult
    public func scanCurrentAccountToLibrary() async -> ScanSummary? {
        guard let account = selectedAccount, let provider = provider(for: account) else { return nil }
        let rootPath = breadcrumbs.last ?? "/"
        setScanningLibrary(true)
        defer { setScanningLibrary(false) }
        let scanner = CloudLibraryScanner(repository: appModel.repository)
        do {
            let summary = try await scanner.scan(provider: provider, accountID: account.id, rootPath: rootPath)
            statusMessage = "扫描完成：新增 \(summary.added) 首（已跳过 \(summary.skipped) 首）"
            return summary
        } catch {
            statusMessage = "扫描入库失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// Unmounts an account, cleans stored secrets/bookmarks, and reloads the strip.
    public func removeAccount(_ account: CloudAccount) async {
        appModel.unmount(accountID: account.id)
        try? keychain.deleteAll(accountID: account.id)
        if account.providerType == .localFiles {
            let helper = LocalFilesProvider(account: account, baseURL: account.serverURL, bookmarkStore: bookmarkStore)
            try? await helper.removeBookmark(name: account.id.uuidString)
        }
        try? await appModel.repository.deleteCloudAccount(id: account.id)
        if selectedAccount?.id == account.id {
            setSelectedAccount(nil)
        }
        await loadAccounts()
    }
}
