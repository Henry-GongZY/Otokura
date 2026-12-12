# Otokura Progress Tracker

> Update status from `[ ]` to `[x]` ONLY after the task's acceptance criteria and verification commands pass with exit code 0.

## Phase 0: Project Scaffolding & AI Collaboration Base
- [x] **T0.1** Write `AGENTS.md`, `WORK_PLAN.md`, and `PROGRESS.md`
- [x] **T0.2** Initialize 5 local Swift Packages, `project.yml`, and `App/` shell (verified: all package tests + xcodegen + iOS Simulator build exit 0)
- [x] **T0.3** Add `.swiftlint.yml` and `scripts/verify.sh`

## Phase 1: Domain Models, Local Library & Metadata Engine
- [x] **T1.1** Define core domain models & protocols (`OtokuraCore`)
- [x] **T1.2** Setup GRDB schema, migrations & FTS5 search (`OtokuraLibrary`)
- [x] **T1.3** Implement audio metadata extractor & LRC parser (`OtokuraLibrary`)
- [x] **T1.4** Implement artwork disk cache & repository queries (`OtokuraLibrary`)

## Phase 2: Core Audio Engine & System Playback Controls
- [x] **T2.1** Audio session & interruption coordinator (`OtokuraAudio`)
- [x] **T2.2** `AVAudioEngine` player + 10-band EQ + playback rate (`OtokuraAudio`)
- [x] **T2.3** Playback queue, shuffle/repeat & sleep timer (`OtokuraAudio`)
- [x] **T2.4** Lock Screen (`MPNowPlayingInfoCenter`), remote commands & AirPlay (`OtokuraAudio`)

## Phase 3: Local Files, WebDAV & Local Streaming Proxy
- [x] **T3.1** Keychain credential store & local files / bookmark provider (`OtokuraCloud`)
- [x] **T3.2** WebDAV client with PROPFIND XML parsing & Range GET (`OtokuraCloud`)
- [x] **T3.3** Local HTTP streaming proxy (`NWListener`) & chunk disk cache (`OtokuraAudio` / `OtokuraCloud`)
- [x] **T3.4** Offline download queue manager & incremental cloud scanner (`OtokuraCloud` / `OtokuraLibrary`)

## Phase 4: Evermusic-Class SwiftUI Interface
- [x] **T4.1** Design system, 4-Tab navigation & persistent MiniPlayer (`OtokuraUI`)
- [x] **T4.2** Library home, category lists & FTS5 debounced search (`OtokuraUI`)
- [x] **T4.3** Playlist management, WebDAV setup, remote file browser & download queue UI (`OtokuraUI`)
- [x] **T4.4** Full-screen Now Playing sheet, synced LRC lyrics & 10-band EQ sheet (`OtokuraUI`)
- [x] **T4.5** Settings & storage/cache cleanup management (`OtokuraUI`)

## Phase 5: Cloud Ecosystem Expansion, SMB & Wi-Fi Transfer
- [x] **T5.1** SMB v2/v3 LAN NAS provider + Bonjour discovery (`OtokuraCloud`)
- [x] **T5.2** OAuth2 PKCE manager + Google Drive / OneDrive / Dropbox providers (`OtokuraCloud`)
- [x] **T5.3** Wi-Fi wireless upload HTTP server (`OtokuraCloud` / `OtokuraUI`)
- [x] **T5.4** Smart playlists & audiobook/podcast position resume (`OtokuraLibrary` / `OtokuraAudio`)

## Phase 6: Extended Formats, System Extensions & Polish
- [x] **T6.1** Extended audio decoder adapter (OGG / Opus / APE / WV) (`OtokuraAudio`)
- [x] **T6.2** Gapless playback & crossfade transitions (`OtokuraAudio`)
- [x] **T6.3** WidgetKit Now Playing widget & Siri AppIntents (`App` / `Widgets`)
- [x] **T6.4** 10k-track benchmark, memory leak audit & App Store privacy checklist (All)

## Phase 7: Doujin Library Schema, Remote Tag Reader & Path Parser
- [ ] **T7.1** Doujin music domain models, `003-doujin-metadata` migration & extended FTS5 (`OtokuraCore` / `OtokuraLibrary`)
- [ ] **T7.2** Remote HTTP Range lightweight tag/artwork header reader & Shift-JIS encoding fix (`OtokuraCloud` / `OtokuraLibrary`)
- [ ] **T7.3** `OtokuraScraper` package & Japanese doujin path/event/catalog/RJ query parser (`OtokuraScraper`)
- [ ] **T7.4** CUE sheet parser (Shift-JIS/UTF-8) & virtual track range playback (`OtokuraLibrary` / `OtokuraAudio`)

## Phase 8: Multi-Source Scraper Engine (Japanese Doujin Ecosystem)
- [ ] **T8.1** Scraper orchestrator, confidence scorer, per-source rate limiter, cache & rollback (`OtokuraScraper`)
- [ ] **T8.2** TouhouDB, VocaDB & THBWiki open API scrapers (`OtokuraScraper`)
- [ ] **T8.3** VGMdb & MusicBrainz + Cover Art Archive scrapers (`OtokuraScraper`)
- [ ] **T8.4** DLsite (`RJ`/`VJ`) scraper & BOOTH / Bandcamp URL structured metadata helper (`OtokuraScraper`)
- [ ] **T8.5** LRCLIB / THBWiki lyrics scraper & bilingual synced LRC parser (`OtokuraScraper` / `OtokuraLibrary`)

## Phase 9: Scraping Workbench UI & Doujin Browsing Experience
- [ ] **T9.1** Scrape center UI, manual candidate matching, field diff preview, field locks & batch queue (`OtokuraUI`)
- [ ] **T9.2** Circle / Event / Original / Folder browsing views, bilingual lyrics UI & Booklet/Scans viewer (`OtokuraUI`)

## Phase 10: Daily-Driver Polish, Audio Loudness & Release Readiness
- [ ] **T10.1** Network policy (`NWPathMonitor` Wi-Fi-only guard), direct cloud tap-to-stream & real-device storage QA (`OtokuraCloud` / `OtokuraAudio` / `OtokuraUI`)
- [ ] **T10.2** ReplayGain / EBU R128 loudness normalization & optional local tag write-back (`OtokuraAudio` / `OtokuraLibrary`)
- [ ] **T10.3** iPad split-view layout, App Icon / visual polish, CarPlay evaluation & TestFlight endurance QA (All)
