# PanMusic Project Guidelines (AGENTS.md)

> This document is the single source of truth for engineering rules in PanMusic. Every AI agent (including GLM 5.3 Flash) MUST read this file and `PROGRESS.md` before making any changes.

## 1. Project Overview

**PanMusic** is an iOS 17+ music player benchmarking Evermusic:
- Cloud & Network storage mounting (WebDAV, SMB, OAuth2 cloud drives, Local files, Wi-Fi transfer)
- Local HTTP Range streaming proxy + chunk caching + offline download queue
- SQLite + FTS5 music library with metadata & LRC lyrics parsing
- `AVAudioEngine`-based playback with 10-band EQ, speed control, gapless/crossfade, Lock Screen & AirPlay

## 2. Repository & Module Boundaries (Strict Dependency Rules)

```
App (PanMusicApp)
 └── PanMusicUI
      ├── PanMusicAudio
      ├── PanMusicLibrary
      └── PanMusicCloud

PanMusicAudio   ──▶ PanMusicCore, PanMusicCloud, PanMusicLibrary
PanMusicLibrary ──▶ PanMusicCore
PanMusicCloud   ──▶ PanMusicCore
PanMusicCore    ──▶ (Foundation only, zero UI/DB/Network dependencies)
```

### Module Responsibilities
- `Packages/PanMusicCore`: Pure Swift domain models (`Track`, `Album`, `Artist`, `Playlist`, `CloudAccount`, `CloudItem`, `DownloadTask`, `EQPreset`, `AudioQualityInfo`) and protocol contracts (`CloudProviderProtocol`, `AudioEngineProtocol`, `LibraryRepositoryProtocol`).
- `Packages/PanMusicLibrary`: GRDB SQLite database, migrations, FTS5 search, `MetadataExtractor`, `LRCParser`, `ArtworkCache`, smart playlists.
- `Packages/PanMusicCloud`: `KeychainStore`, `LocalFilesProvider`, `WebDAVProvider`, `SMBProvider`, OAuth2 PKCE (`GoogleDriveProvider`, `OneDriveProvider`, `DropboxProvider`), `WiFiUploadServer`, `DownloadManager`.
- `Packages/PanMusicAudio`: `LocalStreamingProxy` (`NWListener`), `ChunkCacheManager`, `NativeAudioEngine` (`AVAudioEngine` + `AVAudioUnitEQ` + `AVAudioUnitTimePitch`), `PlaybackCoordinator`, `AudioSessionCoordinator`, `NowPlayingBridge`.
- `Packages/PanMusicUI`: SwiftUI views, `@Observable` ViewModels (`@MainActor`), design tokens, `#Preview` blocks. Must NOT directly access SQLite or raw `URLSession`.
- `App/`: Thin iOS entry point (`PanMusicApp.swift`, `AppContainer.swift`, `Info.plist`, `PanMusic.entitlements`).

## 3. Hard Rules for AI Execution

1. **NEVER hand-edit `.xcodeproj` or `project.pbxproj`.**
   - Always edit `project.yml` or the relevant `Package.swift`, then run `xcodegen generate`.
2. **One Atomic Task Per Session.**
   - Follow `WORK_PLAN.md` task IDs (`T1.1`, `T1.2`, etc.) strictly one at a time.
   - Do NOT jump ahead or refactor unrelated modules.
3. **Swift 6 Concurrency & Safety:**
   - All models in `PanMusicCore` must conform to `Sendable` (and `Codable`, `Identifiable`, `Hashable` where appropriate).
   - All ViewModels and UI coordinators must be `@MainActor`.
   - File I/O, DB access, download queues, and proxy state must use `actor` or safe synchronization.
   - Avoid force unwraps (`!`), `try!`, and `fatalError` in production code.
4. **Testing & Verification Gate:**
   - Every task MUST include unit tests in the corresponding `Tests/` target.
   - Never claim a task is complete until its verification command (`swift test` or `./scripts/verify.sh`) exits with code `0`.
   - Update `PROGRESS.md` ONLY after passing tests.
5. **Code Style:**
   - Keep functions focused, small, and well-structured; avoid duplicating logic across providers.
   - Add concise docstrings to public types, protocols, and methods.
   - Do not leave `TODO` placeholders for required task deliverables.

## 4. Verification Commands

Run package unit tests:
```bash
swift test --package-path Packages/PanMusicCore
swift test --package-path Packages/PanMusicLibrary
swift test --package-path Packages/PanMusicCloud
swift test --package-path Packages/PanMusicAudio
```

Run full verification script:
```bash
./scripts/verify.sh
```
