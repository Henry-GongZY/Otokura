# PanMusic Progress Tracker

> Update status from `[ ]` to `[x]` ONLY after the task's acceptance criteria and verification commands pass with exit code 0.

## Phase 0: Project Scaffolding & AI Collaboration Base
- [x] **T0.1** Write `AGENTS.md`, `WORK_PLAN.md`, and `PROGRESS.md`
- [x] **T0.2** Initialize 5 local Swift Packages, `project.yml`, and `App/` shell (verified: all package tests + xcodegen + iOS Simulator build exit 0)
- [x] **T0.3** Add `.swiftlint.yml` and `scripts/verify.sh`

## Phase 1: Domain Models, Local Library & Metadata Engine
- [ ] **T1.1** Define core domain models & protocols (`PanMusicCore`)
- [ ] **T1.2** Setup GRDB schema, migrations & FTS5 search (`PanMusicLibrary`)
- [ ] **T1.3** Implement audio metadata extractor & LRC parser (`PanMusicLibrary`)
- [ ] **T1.4** Implement artwork disk cache & repository queries (`PanMusicLibrary`)

## Phase 2: Core Audio Engine & System Playback Controls
- [ ] **T2.1** Audio session & interruption coordinator (`PanMusicAudio`)
- [ ] **T2.2** `AVAudioEngine` player + 10-band EQ + playback rate (`PanMusicAudio`)
- [ ] **T2.3** Playback queue, shuffle/repeat & sleep timer (`PanMusicAudio`)
- [ ] **T2.4** Lock Screen (`MPNowPlayingInfoCenter`), remote commands & AirPlay (`PanMusicAudio`)

## Phase 3: Local Files, WebDAV & Local Streaming Proxy
- [ ] **T3.1** Keychain credential store & local files / bookmark provider (`PanMusicCloud`)
- [ ] **T3.2** WebDAV client with PROPFIND XML parsing & Range GET (`PanMusicCloud`)
- [ ] **T3.3** Local HTTP streaming proxy (`NWListener`) & chunk disk cache (`PanMusicAudio` / `PanMusicCloud`)
- [ ] **T3.4** Offline download queue manager & incremental cloud scanner (`PanMusicCloud` / `PanMusicLibrary`)

## Phase 4: Evermusic-Class SwiftUI Interface
- [ ] **T4.1** Design system, 4-Tab navigation & persistent MiniPlayer (`PanMusicUI`)
- [ ] **T4.2** Library home, category lists & FTS5 debounced search (`PanMusicUI`)
- [ ] **T4.3** Playlist management, WebDAV setup, remote file browser & download queue UI (`PanMusicUI`)
- [ ] **T4.4** Full-screen Now Playing sheet, synced LRC lyrics & 10-band EQ sheet (`PanMusicUI`)
- [ ] **T4.5** Settings & storage/cache cleanup management (`PanMusicUI`)

## Phase 5: Cloud Ecosystem Expansion, SMB & Wi-Fi Transfer
- [ ] **T5.1** SMB v2/v3 LAN NAS provider + Bonjour discovery (`PanMusicCloud`)
- [ ] **T5.2** OAuth2 PKCE manager + Google Drive / OneDrive / Dropbox providers (`PanMusicCloud`)
- [ ] **T5.3** Wi-Fi wireless upload HTTP server (`PanMusicCloud` / `PanMusicUI`)
- [ ] **T5.4** Smart playlists & audiobook/podcast position resume (`PanMusicLibrary` / `PanMusicAudio`)

## Phase 6: Extended Formats, System Extensions & Polish
- [ ] **T6.1** Extended audio decoder adapter (OGG / Opus / APE / WV) (`PanMusicAudio`)
- [ ] **T6.2** Gapless playback & crossfade transitions (`PanMusicAudio`)
- [ ] **T6.3** WidgetKit Now Playing widget & Siri AppIntents (`App` / `Widgets`)
- [ ] **T6.4** 10k-track benchmark, memory leak audit & App Store privacy checklist (All)
