import SwiftUI
import PanMusicCore

/// Cloud & Files tab: account mounting, WebDAV setup, remote browser and download queue.
public struct CloudView: View {
    @State private var viewModel: CloudBrowserViewModel
    @State private var showsWebDAVSheet = false
    @State private var showsQueueSheet = false
    @State private var isSelecting = false
    @State private var selectedItemIDs: Set<String> = []

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: CloudBrowserViewModel(appModel: appModel))
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                accountStrip
                breadcrumbBar
                browserBody
            }
            .background(PanMusicTheme.background)
            .navigationTitle("云盘与文件")
            .toolbar { toolbarContent }
            .task {
                await viewModel.loadAccounts()
                await viewModel.reloadDownloadTasks()
            }
            .sheet(isPresented: $showsWebDAVSheet) {
                WebDAVSetupSheet(viewModel: viewModel)
            }
            .sheet(isPresented: $showsQueueSheet) {
                DownloadQueueSheet(viewModel: viewModel)
            }
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if isSelecting && !selectedItemIDs.isEmpty {
                Button("下载(\(selectedItemIDs.count))") {
                    let picked = viewModel.items.filter { selectedItemIDs.contains($0.id) }
                    selectedItemIDs.removeAll()
                    isSelecting = false
                    Task { await viewModel.downloadAll(picked) }
                }
            }
            Button {
                isSelecting.toggle()
                if !isSelecting { selectedItemIDs.removeAll() }
            } label: {
                Image(systemName: isSelecting ? "checkmark.circle.fill" : "checkmark.circle")
            }
            Button {
                showsQueueSheet = true
            } label: {
                Label("队列", systemImage: "arrow.down.circle")
            }
            Button {
                showsWebDAVSheet = true
            } label: {
                Image(systemName: "plus")
            }
        }
    }

    private var accountStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.accounts) { account in
                    let isSelected = viewModel.selectedAccount?.id == account.id
                    Button {
                        selectedItemIDs.removeAll()
                        Task { await viewModel.selectAccount(account) }
                    } label: {
                        Label(account.displayName, systemImage: "externaldrive.connected.to.line.below")
                            .font(PanMusicTheme.captionFont)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(
                                Capsule().fill(
                                    isSelected ? PanMusicTheme.accent : PanMusicTheme.surface))
                            .foregroundStyle(isSelected ? .white : .primary)
                    }
                }
            }
            .padding(.horizontal, PanMusicTheme.contentPadding)
            .padding(.vertical, 8)
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await viewModel.navigateBack() }
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(viewModel.breadcrumbs.isEmpty)

            Text(viewModel.breadcrumbs.last ?? "/")
                .font(PanMusicTheme.captionFont)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Spacer()

            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
        }
        .padding(.horizontal, PanMusicTheme.contentPadding)
        .padding(.vertical, 6)
        .background(PanMusicTheme.surface)
    }

    @ViewBuilder
    private var browserBody: some View {
        if viewModel.accounts.isEmpty {
            ContentUnavailableView(
                "未连接云盘",
                systemImage: "cloud.fill",
                description: Text("点击右上角 + 添加 WebDAV 或挂载本地目录"))
        } else if viewModel.isLoading {
            ProgressView("正在加载目录...")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if viewModel.items.isEmpty {
            ContentUnavailableView(
                "目录为空",
                systemImage: "folder",
                description: Text(viewModel.statusMessage ?? "当前目录下没有音频文件"))
        } else {
            List(viewModel.items) { item in
                itemRow(item)
            }
            .scrollContentBackground(.hidden)
        }
    }

    private func itemRow(_ item: CloudItem) -> some View {
        Button {
            if isSelecting {
                if selectedItemIDs.contains(item.id) {
                    selectedItemIDs.remove(item.id)
                } else {
                    selectedItemIDs.insert(item.id)
                }
            } else {
                Task { await viewModel.open(item) }
            }
        } label: {
            HStack(spacing: 12) {
                if isSelecting {
                    Image(systemName: selectedItemIDs.contains(item.id) ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(PanMusicTheme.accent)
                }
                Image(systemName: item.isDirectory ? "folder.fill" : "music.note")
                    .foregroundStyle(item.isDirectory ? PanMusicTheme.accent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let size = item.fileSizeBytes, !item.isDirectory {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(PanMusicTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if !item.isDirectory && !isSelecting {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct WebDAVSetupSheet: View {
    @Bindable var viewModel: CloudBrowserViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器信息") {
                    TextField("显示名称（如 家庭 NAS）", text: $viewModel.webDAVName)
                    TextField("服务器地址（https://...）", text: $viewModel.webDAVServerURL)
                        .autocorrectionDisabled()
                }
                Section("账号凭据") {
                    TextField("用户名", text: $viewModel.webDAVUsername)
                        .autocorrectionDisabled()
                    SecureField("密码", text: $viewModel.webDAVPassword)
                }
                if let status = viewModel.statusMessage {
                    Section {
                        Text(status)
                            .font(PanMusicTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("添加 WebDAV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("测试并连接") {
                        Task {
                            if await viewModel.addWebDAVAccount() {
                                dismiss()
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct DownloadQueueSheet: View {
    @Bindable var viewModel: CloudBrowserViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.downloadTasks.isEmpty {
                    ContentUnavailableView(
                        "暂无下载任务",
                        systemImage: "arrow.down.circle",
                        description: Text("在云盘目录点击歌曲或批量选择即可离线下载"))
                } else {
                    List {
                        ForEach(viewModel.downloadTasks) { task in
                            taskRow(task)
                        }
                    }
                }
            }
            .navigationTitle("下载队列")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                await viewModel.reloadDownloadTasks()
            }
        }
    }

    private func taskRow(_ task: DownloadTask) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(task.fileName)
                    .font(PanMusicTheme.bodyFont)
                    .lineLimit(1)
                Spacer()
                Text(task.state.rawValue)
                    .font(PanMusicTheme.captionFont)
                    .foregroundStyle(.secondary)
                Button(role: .destructive) {
                    Task { await viewModel.removeDownloadTask(task) }
                } label: {
                    Image(systemName: "trash")
                }
            }
            ProgressView(value: task.progress)
        }
    }
}
