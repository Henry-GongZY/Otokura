import OtokuraCloud
import OtokuraCore
import SwiftUI
import UniformTypeIdentifiers

/// Dedicated OpenList / AList WebDAV preset form (supports Quark, Aliyun Drive, 115, Tianyi, etc.).
struct OpenListSetupForm: View {
    @Bindable var viewModel: CloudBrowserViewModel
    let onConnected: () -> Void

    var body: some View {
        Form {
            Section("OpenList / AList 服务器") {
                TextField("显示名称（如 夸克 / OpenList）", text: $viewModel.webDAVName)
                TextField("服务地址（如 http://192.168.1.10:5244）", text: $viewModel.webDAVServerURL)
                    .autocorrectionDisabled()
                Toggle("信任自签名 HTTPS 证书", isOn: $viewModel.webDAVTrustSelfSigned)
            }
            Section("WebDAV 账号") {
                TextField("用户名", text: $viewModel.webDAVUsername)
                    .autocorrectionDisabled()
                SecureField("密码", text: $viewModel.webDAVPassword)
            }
            Section {
                Text("将自动补全 /dav 路径，并在 302 重定向到夸克/阿里云盘等 CDN 时自动剥离 WebDAV 鉴权头。")
                    .font(OtokuraTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
            if let status = viewModel.statusMessage {
                Section {
                    Text(status)
                        .font(OtokuraTheme.captionFont)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("挂载 OpenList / AList")
        .onAppear {
            if viewModel.webDAVName.isEmpty {
                viewModel.webDAVName = "OpenList"
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(viewModel.isConnecting ? "连接中..." : "测试并连接") {
                    Task {
                        if await viewModel.addOpenListAccount() {
                            onConnected()
                        }
                    }
                }
                .disabled(viewModel.isConnecting)
            }
        }
    }
}

struct LocalFolderSetupForm: View {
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
