import PanMusicCore
import SwiftUI

private enum CloudSheetRoute: String, Identifiable {
    case addSource
    case queue
    case wifi

    var id: String { rawValue }
}

/// Cloud & Files tab: multi-provider mounting, remote browser, library scanning, and download queue.
public struct CloudView: View {
    private let appModel: AppModel
    @State private var viewModel: CloudBrowserViewModel
    @State private var activeSheet: CloudSheetRoute?
    @State private var isSelecting = false
    @State private var selectedItemIDs: Set<String> = []

    public init(appModel: AppModel) {
        self.appModel = appModel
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
            .sheet(item: $activeSheet) { route in
                sheetContent(for: route)
            }
        }
    }

    @ViewBuilder
    private func sheetContent(for route: CloudSheetRoute) -> some View {
        switch route {
        case .addSource:
            AddCloudSourceSheet(viewModel: viewModel)
        case .queue:
            DownloadQueueSheet(viewModel: viewModel)
        case .wifi:
            WiFiTransferSheet(appModel: appModel)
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
                activeSheet = .wifi
            } label: {
                Label("Wi-Fi 传歌", systemImage: "wifi")
            }
            Button {
                activeSheet = .queue
            } label: {
                Label("队列", systemImage: "arrow.down.circle")
            }
            Button {
                activeSheet = .addSource
            } label: {
                Image(systemName: "plus")
            }
        }
    }

    private var accountStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(viewModel.accounts) { account in
                    accountChip(for: account)
                }
            }
            .padding(.horizontal, PanMusicTheme.contentPadding)
            .padding(.vertical, 8)
        }
    }

    private func accountChip(for account: CloudAccount) -> some View {
        let isSelected = viewModel.selectedAccount?.id == account.id
        return Button {
            selectedItemIDs.removeAll()
            Task { await viewModel.selectAccount(account) }
        } label: {
            Label(account.displayName, systemImage: account.providerType.systemImage)
                .font(PanMusicTheme.captionFont)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isSelected ? PanMusicTheme.accent : PanMusicTheme.surface))
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .contextMenu {
            Button {
                Task {
                    await viewModel.selectAccount(account)
                    _ = await viewModel.scanCurrentAccountToLibrary()
                }
            } label: {
                Label("扫描到曲库", systemImage: "arrow.triangle.2.circlepath")
            }
            Button(role: .destructive) {
                Task { await viewModel.removeAccount(account) }
            } label: {
                Label("移除挂载", systemImage: "trash")
            }
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 10) {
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

            if viewModel.selectedAccount != nil {
                Button {
                    Task { _ = await viewModel.scanCurrentAccountToLibrary() }
                } label: {
                    if viewModel.isScanningLibrary {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.down.on.square")
                    }
                }
                .disabled(viewModel.isScanningLibrary)
            }

            Button {
                Task { await viewModel.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .disabled(viewModel.selectedAccount == nil)
        }
        .padding(.horizontal, PanMusicTheme.contentPadding)
        .padding(.vertical, 6)
        .background(PanMusicTheme.surface)
    }

    @ViewBuilder
    private var browserBody: some View {
        if viewModel.accounts.isEmpty {
            ContentUnavailableView {
                Label("未连接云盘或本地目录", systemImage: "cloud.fill")
            } description: {
                Text("支持挂载 Google Drive、OneDrive、Dropbox、SMB/NAS、WebDAV 及本地文件夹")
            } actions: {
                Button("添加存储服务") {
                    activeSheet = .addSource
                }
                .buttonStyle(.borderedProminent)
            }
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
