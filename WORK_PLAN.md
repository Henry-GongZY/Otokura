# PanMusic iOS 开发工作计划（对标 Evermusic · 面向 GLM 5.3 Flash 执行版）

> **目标定位**：打造一款对标 **Evermusic** 的 iOS 全能云端与本地音乐播放器（**PanMusic**），支持挂载主流网盘与私有 NAS（WebDAV / SMB / OAuth 云盘）、无损音频本地与云端串流播放、完整音乐曲库与元数据管理、10 段均衡器与专业播控体验。
> **执行策略**：采用 **XcodeGen + 本地 Swift Package 模块化 + 协议先行 + 原子任务 + 强制自动化验证**，确保 **GLM 5.3 Flash** 每次只修改聚焦的小范围模块并通过测试后推进。

---

## 一、环境前置检查

```bash
# 1. 若 xcodebuild 指向 CommandLineTools，切换为完整 Xcode
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
xcodebuild -version

# 2. 安装 XcodeGen 与 SwiftLint
brew install xcodegen swiftlint

# 3. 验证工程生成与基础构建
./scripts/verify.sh
```

---

## 二、Evermusic 核心能力对标矩阵

| 能力域 | Evermusic 核心功能 | PanMusic MVP (Phase 0-3) | PanMusic 完整版 (Phase 4-6) |
| :--- | :--- | :--- | :--- |
| **数据源连接** | WebDAV, SMB, FTP/SFTP, Google Drive, OneDrive, Dropbox, Box, MEGA, 本地文件, Wi-Fi 传歌 | 本地文件导入（DocumentPicker/文件夹书签）、**WebDAV**（兼容 Alist/NAS/坚果云等） | **SMB v2/v3**、Google Drive、OneDrive、Dropbox、Wi-Fi 网页传歌 |
| **音频播放引擎** | MP3/AAC/M4A/FLAC/ALAC/WAV/AIFF/OGG/Opus/APE/WV，无缝播放、淡入淡出 | 基于 `AVAudioEngine` + 本地 HTTP Range 代理（原生无损 FLAC/ALAC/MP3/AAC/WAV） | 无缝衔接（Gapless）、Crossfade 淡入淡出、扩展解码桥接（OGG/Opus/APE 等） |
| **音效与播控** | 10 段 EQ、预设、倍速、睡眠定时、锁屏/灵动岛/AirPlay、书签记忆 | 锁屏与控制中心、AirPlay、10 段 EQ、倍速（0.5x–2.0x）、睡眠定时 | EQ 自定义预设持久化、播客/有声书断点记忆、音频输出路由信息展示 |
| **曲库与文件管理** | 歌曲/专辑/艺术家/流派/文件夹/歌单、标签解析、封面缓存、歌词 | SQLite(GRDB) + FTS5 全文搜索、标签解析、封面缩略图缓存、歌单管理 | 智能歌单（最近常听/高音质/已缓存）、批量重命名与移动、LRC 同步歌词 |
| **离线与缓存** | 在线边播边存、手动批量下载、缓存上限清理 | 边播边存分块缓存、单曲/文件夹离线下载队列、缓存大小统计与一键清理 | 断点续传、Wi-Fi 仅下载开关、LRU 自动淘汰策略 |
| **系统生态扩展** | CarPlay、Widget、Spotlight | 后台播放、`AudioSession` 中断与拔耳机恢复 | 桌面 Widget、AppIntents / Siri |

---

## 三、技术架构

- **最低支持版本**：`iOS 17.0`
- **语言与并发**：Swift 6 / Strict Concurrency（`async/await` + `actor` + `Sendable`）
- **工程管理**：`XcodeGen`（`project.yml`）+ 5 个本地 Swift Package（`PanMusicCore`, `PanMusicLibrary`, `PanMusicCloud`, `PanMusicAudio`, `PanMusicUI`）
- **数据库**：`GRDB.swift`（SQLite + FTS5 全文检索）
- **核心流媒体设计**：基于 `Network.framework` (`NWListener`) 的本地 `127.0.0.1:<port>` HTTP `Range` 代理 + 分块磁盘缓存，统一支撑 WebDAV / SMB / OAuth 网盘的边播边存与进度拖动。

---

## 四、分阶段原子任务清单

### Phase 0：工程骨架与 AI 协作底座
- **T0.1** 编写 `AGENTS.md`、`WORK_PLAN.md`、`PROGRESS.md`
- **T0.2** 创建 5 个本地 Swift Package、`project.yml` 及 `App/` 壳工程（含后台音频 `UIBackgroundModes: [audio]`）
- **T0.3** 添加 `.swiftlint.yml` 与 `scripts/verify.sh`

### Phase 1：领域模型、本地曲库与元数据引擎
- **T1.1 (`PanMusicCore`)**：定义 `Track`, `Album`, `Artist`, `Playlist`, `CloudAccount`, `CloudItem`, `PlayQueueItem`, `AudioQualityInfo`, `DownloadTask`, `EQPreset`；定义 `CloudProviderProtocol`, `AudioEngineProtocol`, `LibraryRepositoryProtocol`。全部遵守 `Sendable`、`Codable`、`Identifiable`、`Hashable`。
- **T1.2 (`PanMusicLibrary`)**：引入 `GRDB.swift`；建立 `tracks`, `playlists`, `playlist_tracks`, `cloud_accounts`, `download_tasks`, `play_history`, `eq_presets` 表及 `tracks_fts`（FTS5 虚拟表与同步触发器）。用内存 `DatabaseQueue()` 完成迁移、CRUD 与 FTS5 搜索测试。
- **T1.3 (`PanMusicLibrary`)**：实现 `MetadataExtractor`（`AVURLAsset` 提取标题/歌手/专辑/时长/封面/音质信息）与 `LRCParser`（解析 `[mm:ss.xx]` 时间轴与元标签，支持二分查找当前行）。
- **T1.4 (`PanMusicLibrary`)**：实现 `ArtworkCache`（`NSCache` + 磁盘 SHA256 LRU 缩略图缓存）与 `GRDBLibraryRepository`（按歌手/专辑/流派/最近添加/最近播放/收藏聚合查询、歌单增删改与排序）。

### Phase 2：核心音频引擎与系统级播控
- **T2.1 (`PanMusicAudio`)**：实现 `AudioSessionCoordinator`（`.playback` 后台类别、来电中断暂停/恢复、拔耳机自动暂停、Route 变化状态发布）。
- **T2.2 (`PanMusicAudio`)**：实现 `NativeAudioEngine`（`AVAudioPlayerNode -> AVAudioUnitTimePitch -> AVAudioUnitEQ(10 bands: 32Hz..16kHz) -> mainMixerNode`），支持 Play/Pause/Seek/Rate(0.5–2.0)/10 段 EQ(-12dB..+12dB) 与内置预设。
- **T2.3 (`PanMusicAudio`)**：实现 `PlaybackCoordinator`（`@MainActor @Observable`），管理播放队列、洗牌/循环、上一曲（>3s 归零 vs <=3s 切上一首）、下一曲、播放历史写入与睡眠定时器。
- **T2.4 (`PanMusicAudio`)**：实现 `NowPlayingBridge`，同步元数据、缩放封面与进度至 `MPNowPlayingInfoCenter`，注册 `MPRemoteCommandCenter`（播放/暂停/上下曲/进度拖动/快进快退 15s）。

### Phase 3：本地文件、WebDAV 云盘与本地流媒体代理
- **T3.1 (`PanMusicCloud`)**：实现 `KeychainStore` 与 `LocalFilesProvider`（DocumentPicker 安全书签持久化、沙盒 `Documents` 目录扫描、音频后缀过滤）。
- **T3.2 (`PanMusicCloud`)**：实现 `WebDAVProvider`（Basic/Digest 认证、可选自签名证书信任、`PROPFIND` Depth:1 XML 解析、中文路径编解码、`GET` 带 `Range` 分段读取）。
- **T3.3 (`PanMusicAudio` / `PanMusicCloud`)**：基于 `NWListener` 实现 `LocalStreamingProxy`（监听随机本地端口响应 `Range` 请求）与 `ChunkCacheManager`（512KB 分块落盘缓存，二次请求命中缓存）。
- **T3.4 (`PanMusicCloud` / `PanMusicLibrary`)**：实现 `DownloadManager`（`actor` 控制最大并发 3、进度 `AsyncStream`、暂停/恢复/重试/取消、完成更新 `localFilePath`）与 `CloudLibraryScanner`（递归增量扫描云盘目录并去重入库）。

### Phase 4：对标 Evermusic 的 SwiftUI 完整界面
- **T4.1 (`PanMusicUI`)**：设计系统（暗黑主题 + 专辑主色提取）、4-Tab 导航（曲库 / 歌单 / 云盘与文件 / 设置）及底部持久悬浮 `MiniPlayerBar`。
- **T4.2 (`PanMusicUI`)**：曲库首页快捷网格与二级分类列表（全部歌曲/艺术家/专辑/流派/收藏/最近播放）+ 200ms 防抖 FTS5 全局搜索。
- **T4.3 (`PanMusicUI`)**：歌单管理（增删改、拖拽排序）、WebDAV 添加与测试连接、云盘面包屑文件浏览器、多选批量操作与下载队列页面。
- **T4.4 (`PanMusicUI`)**：全屏 NowPlaying Sheet（动态模糊封面、音质徽章、AirPlay `AVRoutePickerView`、播放队列弹窗、LRC 点击跳转歌词、10 段 EQ 滑块弹窗）。
- **T4.5 (`PanMusicUI`)**：设置页与存储管理（封面缓存/流媒体缓存/离线歌曲容量分项统计、缓存上限配置、一键清理缓存、Wi-Fi 仅下载开关）。

### Phase 5：网盘生态扩展、SMB 与 Wi-Fi 传歌
- **T5.1 (`PanMusicCloud`)**：集成 `AMSMB2`，实现 `SMBProvider`（v2/v3 认证 + Bonjour `_smb._tcp` 局域网自动发现）。
- **T5.2 (`PanMusicCloud`)**：实现 `OAuthSessionManager`（`ASWebAuthenticationSession` + PKCE + Refresh Token 自动续期）及 `GoogleDriveProvider`、`OneDriveProvider`、`DropboxProvider`。
- **T5.3 (`PanMusicCloud` / `PanMusicUI`)**：基于 `Network.framework` 实现 Wi-Fi 无线传歌内嵌 HTTP 上传服务器（局域网浏览器拖拽上传自动入库）。
- **T5.4 (`PanMusicLibrary` / `PanMusicAudio`)**：实现智能歌单规则查询与播客/有声书断点记忆恢复。

### Phase 6：进阶音质格式、系统生态与打磨上线
- **T6.1 (`PanMusicAudio`)**：扩展解码适配（OGG / Opus / APE / WV 解码桥接为 PCM Buffer 送入 `AVAudioEngine`）。
- **T6.2 (`PanMusicAudio`)**：`AVAudioPlayerNode` 预调度实现 Gapless 无缝播放与 1–10s Crossfade 淡入淡出。
- **T6.3 (`App` / `Widgets`)**：新增 `WidgetKit` 桌面微件与 `AppIntents` Siri 播控。
- **T6.4 (All)**：10,000 首曲目滚动与检索压测（< 50ms）、Instruments 内存泄漏检查、`Info.plist` 权限与真机 Release 验收。

---

## 五、GLM 5.3 Flash 派单 Prompt 模板

```text
请先阅读根目录下的 AGENTS.md 和 PROGRESS.md。

本次仅执行任务：【例如：T1.1 定义核心领域模型与统一协议】

具体要求：
1. 修改范围：仅修改 Packages/PanMusicCore 下的源码与测试，不修改其他模块。
2. 功能要求：【粘贴本任务描述与边界】。
3. 编写充分的单元测试，严格遵守 Swift 6 Sendable/并发规范，禁止使用 `!`。
4. 完成后运行：
   swift test --package-path Packages/PanMusicCore
   确认退出码为 0 后，更新 PROGRESS.md 勾选对应条目并汇报测试结果。
```
