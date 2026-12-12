# Otokura（音藏）

> [!CAUTION]
> **早期开发声明 / Work-in-Progress Disclaimer**
>
> - 本项目目前**尚未迭代完成**，仍处于早期实验与快速开发阶段（架构、数据库结构、UI 交互与协议细节均可能随时发生破坏性变更）。
> - 部分网盘/真机功能尚需进一步真机调试与完善，**不保证稳定性、数据安全性或生产可用性**。
> - **任何个人或组织下载、编译、运行或分发本项目产生的风险与后果均需自行承担（Use and download at your own risk）。**

---

## 项目简介

**Otokura（音藏）** 是一个面向 iOS 17+ 的多协议云盘与本地音声/音乐播放器，主打日本同人音声与同人音乐收藏体验，同时完整支持主流无损音乐场景，采用模块化 Swift Package 架构（Swift 6 / SwiftUI / GRDB + FTS5 / `AVAudioEngine`）：

- `Packages/OtokuraCore`：纯 Swift 领域模型与核心协议契约
- `Packages/OtokuraLibrary`：GRDB SQLite 曲库、FTS5 全文检索、封面磁盘缓存与智能歌单
- `Packages/OtokuraCloud`：WebDAV、SMB v2/v3（`AMSMB2` + Bonjour）、Google Drive / OneDrive / Dropbox OAuth2 PKCE、本地目录书签与 Wi-Fi 无线传歌
- `Packages/OtokuraAudio`：本地 HTTP Range 流式代理（`NWListener`）、分片缓存、`AVAudioEngine` + 10 段 EQ / 变速 / 无缝播放 / 交叉淡入淡出、锁屏与 AirPlay 控制
- `Packages/OtokuraUI`：SwiftUI 四标签页界面与 `@Observable` ViewModels
- `App` & `Widgets`：iOS 主工程入口、Siri AppIntents 与 WidgetKit 桌面小组件

## 本地构建与验证

项目使用 XcodeGen 管理 `.xcodeproj`：

```bash
xcodegen generate
./scripts/verify.sh
```
