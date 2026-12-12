import OtokuraCore
import SwiftUI

struct DownloadQueueSheet: View {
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
                    .font(OtokuraTheme.bodyFont)
                    .lineLimit(1)
                Spacer()
                Text(task.state.rawValue)
                    .font(OtokuraTheme.captionFont)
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
