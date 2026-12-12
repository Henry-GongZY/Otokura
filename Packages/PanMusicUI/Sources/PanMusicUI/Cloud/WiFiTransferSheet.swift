import PanMusicCloud
import PanMusicCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Sheet presenting the Wi-Fi wireless upload server status, LAN URL, and live uploaded tracks.
public struct WiFiTransferSheet: View {
    @State private var viewModel: WiFiTransferViewModel
    @State private var copiedAddress = false
    @Environment(\.dismiss) private var dismiss

    public init(appModel: AppModel) {
        _viewModel = State(initialValue: WiFiTransferViewModel(appModel: appModel))
    }

    public init(viewModel: WiFiTransferViewModel) {
        _viewModel = State(initialValue: viewModel)
    }

    public var body: some View {
        NavigationStack {
            List {
                serverStatusSection
                if let url = viewModel.serverURL {
                    addressSection(url: url)
                }
                uploadedFilesSection
            }
            .scrollContentBackground(.hidden)
            .background(PanMusicTheme.background)
            .navigationTitle("Wi-Fi 无线传歌")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        Task {
                            await viewModel.stopServer()
                            dismiss()
                        }
                    }
                }
            }
            .task {
                await viewModel.startServer()
            }
            .onDisappear {
                Task { await viewModel.stopServer() }
            }
        }
    }

    private var serverStatusSection: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: viewModel.isRunning ? "wifi" : "wifi.slash")
                    .font(.title2)
                    .foregroundStyle(viewModel.isRunning ? PanMusicTheme.accent : .secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.isRunning ? "局域网服务运行中" : "服务已停止")
                        .font(PanMusicTheme.bodyFont.weight(.semibold))
                    Text(viewModel.errorMessage ?? viewModel.statusMessage ?? "确保电脑与手机连接同一 Wi-Fi")
                        .font(PanMusicTheme.captionFont)
                        .foregroundStyle(viewModel.errorMessage == nil ? Color.secondary : Color.red)
                }
                Spacer()
                Button(viewModel.isRunning ? "停止" : "启动") {
                    Task { await viewModel.toggleServer() }
                }
                .buttonStyle(.borderedProminent)
                .tint(viewModel.isRunning ? Color.secondary : PanMusicTheme.accent)
            }
            .padding(.vertical, 4)
        }
    }

    private func addressSection(url: URL) -> some View {
        Section("在电脑浏览器打开以下地址") {
            HStack {
                Text(url.absoluteString)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .lineLimit(1)
                Spacer()
                Button {
                    copyToPasteboard(url.absoluteString)
                    copiedAddress = true
                } label: {
                    Label(copiedAddress ? "已复制" : "复制", systemImage: copiedAddress ? "checkmark" : "doc.on.doc")
                        .font(PanMusicTheme.captionFont)
                }
                .buttonStyle(.bordered)
            }
            Text("支持拖拽 FLAC / ALAC / MP3 / M4A / WAV / AIFF / OGG / Opus 文件，上传完成后自动加入曲库。")
                .font(PanMusicTheme.captionFont)
                .foregroundStyle(.secondary)
        }
    }

    private var uploadedFilesSection: some View {
        Section("本次已接收 (\(viewModel.uploadedFiles.count))") {
            if viewModel.uploadedFiles.isEmpty {
                ContentUnavailableView(
                    "等待传输",
                    systemImage: "arrow.up.doc",
                    description: Text("在浏览器拖入音频文件后会实时显示在这里")
                )
            } else {
                ForEach(viewModel.uploadedFiles) { record in
                    HStack(spacing: 12) {
                        Image(systemName: "music.note")
                            .foregroundStyle(PanMusicTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.fileName)
                                .font(PanMusicTheme.bodyFont)
                                .lineLimit(1)
                            Text(ByteCountFormatter.string(fromByteCount: record.fileSizeBytes, countStyle: .file))
                                .font(PanMusicTheme.captionFont)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if record.trackID != nil {
                            Text("已入库")
                                .font(PanMusicTheme.captionFont)
                                .foregroundStyle(PanMusicTheme.accent)
                        }
                    }
                }
            }
        }
    }

    private func copyToPasteboard(_ text: String) {
        #if canImport(UIKit)
        UIPasteboard.general.string = text
        #endif
    }
}
