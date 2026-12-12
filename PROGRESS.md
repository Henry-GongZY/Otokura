# PanMusic Progress Tracker

> Update status from `[ ]` to `[x]` ONLY after the task's acceptance criteria and verification commands pass with exit code 0.

## Phase 0: Project Scaffolding & AI Collaboration Base
- [x] **T0.1** Write `AGENTS.md`, `WORK_PLAN.md`, and `PROGRESS.md`
- [x] **T0.2** Initialize 5 local Swift Packages, `project.yml`, and `App/` shell (verified: all package tests + xcodegen + iOS Simulator build exit 0)
- [x] **T0.3** Add `.swiftlint.yml` and `scripts/verify.sh`

## Phase 1: Domain Models, Local Library & Metadata Engine
- [x] **T1.1** Define core domain models & protocols (`PanMusicCore`)
- [x] **T1.2** Setup GRDB schema, migrations & FTS5 search (`PanMusicLibrary`)
- [x] **T1.3** Implement audio metadata extractor & LRC parser (`PanMusicLibrary`)
- [x] **T1.4** Implement artwork disk cache & repository queries (`PanMusicLibrary`)

## Phase 2: Core Audio Engine & System Playback Controls
- [x] **T2.1** Audio session & interruption coordinator (`PanMusicAudio`)
- [x] **T2.2** `AVAudioEngine` player + 10-band EQ + playback rate (`PanMusicAudio`)
- [x] **T2.3** Playback queue, shuffle/repeat & sleep timer (`PanMusicAudio`)
- [x] **T2.4** Lock Screen (`MPNowPlayingInfoCenter`), remote commands & AirPlay (`PanMusicAudio`)

## Phase 3: Local Files, WebDAV & Local Streaming Proxy
- [x] **T3.1** Keychain credential store & local files / bookmark provider (`PanMusicCloud`)
- [x] **T3.2** WebDAV client with PROPFIND XML parsing & Range GET (`PanMusicCloud`)
- [x] **T3.3** Local HTTP streaming proxy (`NWListener`) & chunk disk cache (`PanMusicAudio` / `PanMusicCloud`)
- [x] **T3.4** Offline download queue manager & incremental cloud scanner (`PanMusicCloud` / `PanMusicLibrary`)

## Phase 4: Evermusic-Class SwiftUI Interface
- [x] **T4.1** Design system, 4-Tab navigation & persistent MiniPlayer (`PanMusicUI`)
- [x] **T4.2** Library home, category lists & FTS5 debounced search (`PanMusicUI`)
- [x] **T4.3** Playlist management, WebDAV setup, remote file browser & download queue UI (`PanMusicUI`)
- [x] **T4.4** Full-screen Now Playing sheet, synced LRC lyrics & 10-band EQ sheet (`PanMusicUI`)
- [x] **T4.5** Settings & storage/cache cleanup management (`PanMusicUI`)

## Phase 5: Cloud Ecosystem Expansion, SMB & Wi-Fi Transfer
- [x] **T5.1** SMB v2/v3 LAN NAS provider + Bonjour discovery (`PanMusicCloud`)
- [x] **T5.2** OAuth2 PKCE manager + Google Drive / OneDrive / Dropbox providers (`PanMusicCloud`)
- [x] **T5.3** Wi-Fi wireless upload HTTP server (`PanMusicCloud` / `PanMusicUI`)
- [x] **T5.4** Smart playlists & audiobook/podcast position resume (`PanMusicLibrary` / `PanMusicAudio`)

## Phase 6: Extended Formats, System Extensions & Polish
- [x] **T6.1** Extended audio decoder adapter (OGG / Opus / APE / WV) (`PanMusicAudio`)
- [x] **T6.2** Gapless playback & crossfade transitions (`PanMusicAudio`)
- [x] **T6.3** WidgetKit Now Playing widget & Siri AppIntents (`App` / `Widgets`)
- [x] **T6.4** 10k-track benchmark, memory leak audit & App Store privacy checklist (All)

## Phase 7: Doujin Library Schema, Remote Tag Reader & Path Parser
- [ ] **T7.1** Doujin music domain models, `003-doujin-metadata` migration & extended FTS5 (`PanMusicCore` / `PanMusicLibrary`)
- [ ] **T7.2** Remote HTTP Range lightweight tag/artwork header reader & Shift-JIS encoding fix (`PanMusicCloud` / `PanMusicLibrary`)
- [ ] **T7.3** `PanMusicScraper` package & Japanese doujin path/event/catalog/RJ query parser (`PanMusicScraper`)
- [ ] **T7.4** CUE sheet parser (Shift-JIS/UTF-8) & virtual track range playback (`PanMusicLibrary` / `PanMusicAudio`)

## Phase 8: Multi-Source Scraper Engine (Japanese Doujin Ecosystem)
- [ ] **T8.1** Scraper orchestrator, confidence scorer, per-source rate limiter, cache & rollback (`PanMusicScraper`)
- [ ] **T8.2** TouhouDB, VocaDB & THBWiki open API scrapers (`PanMusicScraper`)
- [ ] **T8.3** VGMdb & MusicBrainz + Cover Art Archive scrapers (`PanMusicScraper`)
- [ ] **T8.4** DLsite (`RJ`/`VJ`) scraper & BOOTH / Bandcamp URL structured metadata helper (`PanMusicScraper`)
- [ ] **T8.5** LRCLIB / THBWiki lyrics scraper & bilingual synced LRC parser (`PanMusicScraper` / `PanMusicLibrary`)

## Phase 9: Scraping Workbench UI & Doujin Browsing Experience
- [ ] **T9.1** Scrape center UI, manual candidate matching, field diff preview, field locks & batch queue (`PanMusicUI`)
- [ ] **T9.2** Circle / Event / Original / Folder browsing views, bilingual lyrics UI & Booklet/Scans viewer (`PanMusicUI`)

## Phase 10: Daily-Driver Polish, Audio Loudness & Release Readiness
- [ ] **T10.1** Network policy (`NWPathMonitor` Wi-Fi-only guard), direct cloud tap-to-stream & real-device storage QA (`PanMusicCloud` / `PanMusicAudio` / `PanMusicUI`)
- [ ] **T10.2** ReplayGain / EBU R128 loudness normalization & optional local tag write-back (`PanMusicAudio` / `PanMusicLibrary`)
- [ ] **T10.3** iPad split-view layout, App Icon / visual polish, CarPlay evaluation & TestFlight endurance QA (All)
