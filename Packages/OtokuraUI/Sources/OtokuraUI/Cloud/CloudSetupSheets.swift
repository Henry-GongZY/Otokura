import OtokuraCloud
import OtokuraCore
import SwiftUI
import UniformTypeIdentifiers

/// Unified sheet presenting all supported cloud drives, LAN protocols, and local folder mounts.
struct AddCloudSourceSheet: View {
    @Bindable var viewModel: CloudBrowserViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("云盘服务") {
                    ForEach(CloudMountKind.cloudDrives) { kind in
                        cloudDriveRow(kind)
                    }
                }
                Section("局域网与本地存储") {
                    ForEach(CloudMountKind.networkAndLocal) { kind in
                        NavigationLink(value: kind) {
                            sourceRow(kind)
                        }
                    }
                }
                if let status = viewModel.statusMessage {
                    Section {
                        Text(status)
                            .font(OtokuraTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("添加存储服务")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .navigationDestination(for: CloudMountKind.self) { kind in
                destinationView(for: kind)
            }
        }
    }

    @ViewBuilder
    private func cloudDriveRow(_ kind: CloudMountKind) -> some View {
        if viewModel.hasBuiltInOAuth(for: kind.providerType) {
            HStack(spacing: 12) {
                Button {
                    Task {
                        if await viewModel.quickConnectOAuth(kind.providerType) {
                            dismiss()
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        sourceRow(kind)
                        Spacer()
                        Text("一键登录")
                            .font(OtokuraTheme.captionFont)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(OtokuraTheme.accent.opacity(0.18)))
                            .foregroundStyle(OtokuraTheme.accent)
                    }
                }
                .disabled(viewModel.isConnecting)

                NavigationLink(value: kind) {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
        } else {
            NavigationLink(value: kind) {
                sourceRow(kind)
            }
        }
    }

    private func sourceRow(_ kind: CloudMountKind) -> some View {
        HStack(spacing: 12) {
            Image(systemName: kind.systemImage)
                .font(.title3)
                .foregroundStyle(OtokuraTheme.accent)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(kind.displayName)
                    .font(OtokuraTheme.bodyFont)
                Text(kind.subtitle)
                    .font(OtokuraTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func destinationView(for kind: CloudMountKind) -> some View {
        switch kind {
        case .googleDrive, .oneDrive, .dropbox:
            OAuthSetupForm(viewModel: viewModel, kind: kind, onConnected: { dismiss() })
        case .smb:
            SMBSetupForm(viewModel: viewModel, onConnected: { dismiss() })
        case .webDAV:
            WebDAVSetupForm(viewModel: viewModel, onConnected: { dismiss() })
        case .localFiles:
            LocalFolderSetupForm(viewModel: viewModel, onConnected: { dismiss() })
        }
    }
}

private struct OAuthSetupForm: View {
    @Bindable var viewModel: CloudBrowserViewModel
    let kind: CloudMountKind
    let onConnected: () -> Void
    @State private var showsAdvanced = false

    private var hasBuiltIn: Bool {
        viewModel.hasBuiltInOAuth(for: kind.providerType)
    }

    var body: some View {
        Form {
            Section("账号信息") {
                TextField("显示名称", text: $viewModel.oauthDisplayName)
                statusBadgeRow
            }
            Section {
                Button {
                    Task {
                        if await viewModel.addOAuthAccount(kind.providerType) {
                            onConnected()
                        }
                    }
                } label: {
                    HStack {
                        Spacer()
                        Text(viewModel.isConnecting ? "正在跳转授权..." : "前往网页登录并挂载")
                            .fontWeight(.semibold)
                        Spacer()
                    }
                }
                .disabled(viewModel.isConnecting)
            }
            advancedSection
            if let status = viewModel.statusMessage {
                Section {
                    Text(status)
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("挂载 \(kind.displayName)")
        .onAppear {
            viewModel.prepareOAuthForm(for: kind.providerType)
            showsAdvanced = viewModel.oauthClientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        .onChange(of: viewModel.oauthClientID) { _, _ in
            viewModel.syncGoogleRedirectURI(for: kind.providerType)
        }
    }

    private var statusBadgeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: hasBuiltIn ? "checkmark.seal.fill" : "info.circle")
                .foregroundStyle(hasBuiltIn ? OtokuraTheme.accent : .secondary)
            Text(hasBuiltIn
                 ? "已加载内置 OAuth 配置，可直接跳转网页登录。"
                 : "当前构建未内置 Client ID；可在本地 Config/OAuth.xcconfig.local 配置一次，或在下方临时填写。")
                .font(OtokuraTheme.captionFont)
                .foregroundStyle(.secondary)
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("高级设置（自定义 OAuth 应用）", isExpanded: $showsAdvanced) {
                TextField("OAuth Client ID", text: $viewModel.oauthClientID)
                    .autocorrectionDisabled()
                if kind == .oneDrive {
                    TextField("Tenant（默认 common）", text: $viewModel.oauthTenant)
                        .autocorrectionDisabled()
                }
                TextField("Redirect URI", text: $viewModel.oauthRedirectURI)
                    .autocorrectionDisabled()
                Text(redirectHintText)
                    .font(OtokuraTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var redirectHintText: String {
        if kind == .googleDrive {
            return "Google iOS 应用需使用反向 Client ID 回调（粘贴 Client ID 后自动生成），令牌仅保存在系统钥匙串。"
        }
        return "默认回调地址为 \(CloudProviderFactory.defaultOAuthRedirectString)，令牌仅保存在系统钥匙串中。"
    }
}

private struct SMBSetupForm: View {
    @Bindable var viewModel: CloudBrowserViewModel
    let onConnected: () -> Void

    var body: some View {
        Form {
            discoveredSection
            Section("服务器配置") {
                TextField("显示名称（如 群晖 NAS）", text: $viewModel.smbName)
                TextField("主机或 IP（如 nas.local）", text: $viewModel.smbHost)
                    .autocorrectionDisabled()
                TextField("端口（默认 445）", text: $viewModel.smbPort)
                    .autocorrectionDisabled()
                TextField("共享目录名（留空可浏览全部共享）", text: $viewModel.smbShareName)
                    .autocorrectionDisabled()
            }
            Section("凭据与安全") {
                TextField("用户名（留空使用访客）", text: $viewModel.smbUsername)
                    .autocorrectionDisabled()
                SecureField("密码", text: $viewModel.smbPassword)
                Toggle("强制 SMB3 传输加密", isOn: $viewModel.smbRequireEncryption)
            }
            if let status = viewModel.statusMessage {
                Section {
                    Text(status)
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("添加 SMB / NAS")
        .task {
            viewModel.startSMBDiscovery()
        }
        .onDisappear {
            Task { await viewModel.stopSMBDiscovery() }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(viewModel.isConnecting ? "连接中..." : "测试并连接") {
                    Task {
                        if await viewModel.addSMBAccount() {
                            onConnected()
                        }
                    }
                }
                .disabled(viewModel.isConnecting)
            }
        }
    }

    private var discoveredSection: some View {
        Section {
            if viewModel.discoveredSMBServers.isEmpty {
                HStack(spacing: 8) {
                    if viewModel.isScanningSMB {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text("正在扫描局域网 Bonjour SMB 设备...")
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(viewModel.discoveredSMBServers) { server in
                    Button {
                        Task { await viewModel.selectDiscoveredSMB(server) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(server.name)
                                .foregroundStyle(.primary)
                            Text(server.host ?? "点击解析局域网地址")
                                .font(OtokuraTheme.captionFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text("局域网发现")
        }
    }
}

struct WebDAVSetupForm: View {
    @Bindable var viewModel: CloudBrowserViewModel
    let onConnected: () -> Void

    var body: some View {
        Form {
            Section("服务器信息") {
                TextField("显示名称（如 家庭 Alist）", text: $viewModel.webDAVName)
                TextField("服务器地址（https://...）", text: $viewModel.webDAVServerURL)
                    .autocorrectionDisabled()
                Toggle("信任自签名 HTTPS 证书", isOn: $viewModel.webDAVTrustSelfSigned)
            }
            Section("账号凭据") {
                TextField("用户名", text: $viewModel.webDAVUsername)
                    .autocorrectionDisabled()
                SecureField("密码", text: $viewModel.webDAVPassword)
            }
            if let status = viewModel.statusMessage {
                Section {
                    Text(status)
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("添加 WebDAV")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(viewModel.isConnecting ? "连接中..." : "测试并连接") {
                    Task {
                        if await viewModel.addWebDAVAccount() {
                            onConnected()
                        }
                    }
                }
                .disabled(viewModel.isConnecting)
            }
        }
    }
}

private struct LocalFolderSetupForm: View {
    @Bindable var viewModel: CloudBrowserViewModel
    let onConnected: () -> Void
    @State private var showsFolderPicker = false

    var body: some View {
        List {
            Section("快速挂载") {
                Button {
                    Task {
                        if await viewModel.mountAppDocumentsFolder() {
                            onConnected()
                        }
                    }
                } label: {
                    Label("挂载 App 文稿目录", systemImage: "doc.on.doc")
                }
                Button {
                    showsFolderPicker = true
                } label: {
                    Label("从「文件」选择外部目录...", systemImage: "folder.badge.plus")
                }
            }
            Section {
                Text("通过系统「文件」选择器授权的目录将保存安全书签，重开应用后仍可访问。")
                    .font(OtokuraTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("挂载本地目录")
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            if case .success(let folderURL) = result {
                Task {
                    if await viewModel.mountLocalFolder(url: folderURL) {
                        onConnected()
                    }
                }
            }
        }
    }
}
