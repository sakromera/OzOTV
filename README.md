# OzOTV

Native SwiftUI media player for **Apple TV (tvOS)**, **iPhone**, and **iPad (iOS/iPadOS)** powered by **VLCKit 4** (`4.0.0-a22`) for Xtream-compatible playlists and standard HLS/MP4 streams.

> **Disclaimer:** OzOTV is a media player only. It does not host, provide, or sell channels, playlists, or subscriptions. Users supply their own provider credentials or use the built-in legal public demo streams.

---

## Features

### Playback & Player Controls
- **YouTube-style player HUD** on both Apple TV and iPhone/iPad with edge-to-edge scrubber, chapter tick marks, and an on-demand **Episodes / Channels** carousel below the controls (hidden by default; slides up cleanly on toggle).
- **Responsive tvOS scrubbing:** Continuous Siri Remote trackpad pan with velocity scaling plus duration-aware accelerated D-pad scrubbing, live delta tooltip, and idle Left/Right quick-skip.
- **Mobile touch controls (iPhone & iPad):** Picture-in-Picture (native `VLCPictureInPictureDrawable`), AirPlay audio route picker, double-tap seek with ripple, press-and-hold 2× VOD speed, left/right vertical swipe for brightness & volume, haptic feedback, and **Screen Lock**.
- **Lean Cinema Options & Broadcast Tuning:** Sleep Timer, Playback Speed (`0.5×–2×`), Audio Delay (`±50ms`), Subtitle Delay (`±100ms`), Subtitle Size/Color/Background, Aspect Ratio, multi-track Audio & Subtitle switching with auto-remembered languages, External Subtitle search (OpenSubtitles) & `.srt`/`.vtt` side-loading, Broadcast Deinterlace (`Auto`/`Off`/`Yadif 2x`), Audio Loudness Normalization & Boost (`100%–200%`), Software Decoder fallback, and live **Stream Diagnostics ("Stats for Nerds")**.
- **Send to Apple TV (Bonjour Handoff):** Push the currently playing Live channel, Movie, or Episode (at its exact timestamp) from iPhone/iPad straight to Apple TV over local Wi-Fi for native VLCKit 4K playback.
- **Multi-View Split Screen:** Watch 2, 3 (`1+2`), or 4 (`2×2`) live channels simultaneously on Apple TV & iPad/iPhone with tap/click audio focus switching and Xtream `max_connections` awareness.
- **TV Guide Grid, Catch-Up TV & Program Reminders:** Full horizontal EPG timeline, Xtream/M3U Catch-Up timeshift replay for past programs, and iOS local notification reminders (`5m` before start).
- **M3U / M3U8 Playlists & Smart XMLTV EPG Auto-Linker:** Connect either Xtream Codes accounts or M3U/M3U8 playlist URLs / local `.m3u` files with custom `.xml` / `.xml.gz` XMLTV feeds (disk-streamed decompression) or selectable regional public EPG packs (`epgshare01` / `open-epg` / `epg.pw`), normalized channel fingerprinting, 12-hour disk caching, sibling-stream & iCloud-synced manual overrides, global + per-channel EPG time-shift offsets, live/upcoming EPG program search with VOD **On-Demand** cross-links, **Live Sports / Movies On TV Right Now** shelves, in-player Catch-Up **Start Over**, and tvOS kickoff alerts.
- **Custom Channel Lists, Pinned Categories & Instant Zapping:** Organize and reorder custom Live TV folders, reorder Favourites, pin categories to the top, and jump back instantly with **Last Channel Recall**.
- **Multi-User & Kids Profiles:** Separate Watch History, Favourites, Watch Later, Custom Lists, and age limits per profile (with Parental PIN protection when exiting Kids Mode), plus optional **Trakt.tv** scrobbling and iOS **Siri App Intents + Spotlight** search.
- **Chapter Navigation & Auto-Play Next:** Automatic chapter jump buttons & jump list when offered by the stream, plus clean end-of-episode auto-advance without intrusive credits popups.
- **Smart Auto-Reconnect:** Quiet exponential-backoff reconnect (`1.5s → 3s → 6s`) on unexpected drops with a fallback **Retry** button.
- **Low Data Mode (Auto-Switch):** `Off` / `Auto (Cellular / System)` / `Always On` — automatically plays lower-quality `SD`/`LOW`/`HD` sibling streams when available, caps adaptive HLS streams (`480p`), disables tvOS focus previews and automatic background refreshes, and lets you toggle **Full Quality** per stream in Player Options.

### Library, Discovery & Sync
- **Instant Disk Library Cache:** Account-scoped local cache with configurable auto-refresh (`24h`, `72h`, manual) and instant startup.
- **Scoped Search:** Dedicated scoped search button & screen across Home (`All Titles`), Live TV, Movies, and Series.
- **Live TV & EPG:** Live channel preview on focus (tvOS), live-edge lag indicator with **Go Live** reset, short EPG Now/Next schedules, and channel logo enrichment.
- **Continue Watching, Watch Later, Favourites & Top Shelf:** Resume VOD playback across sessions, queue titles in **Watch Later** (shown below Continue Watching on Home and as its own Apple TV **Top Shelf** row alongside Continue Watching & Favourites), and sync via iCloud Key-Value storage across devices.
- **Offline Downloads (iPhone/iPad & Apple TV):** Sequential IPTV-safe VOD downloader (`1` active download at a time, Wi-Fi-only by default with optional iOS Cellular toggle) for Movies and Series episodes with Pause/Resume, floating progress popup, live transfer speed, card progress badges, in-player download with automatic local-file handoff on completion, and Home **Downloads** shelf & manager.
- **On-Device Taste Profile & Live Sports:** Optional 4-step **Personalize OzOTV** wizard (Content Languages, Genres, Sports, Format/Era, and title picks) plus **Already Watched** and **Not Interested** context actions — synced across Apple TV & iPhone/iPad via iCloud.
- **Multi-Provider & Quick Setup:** Save and switch between multiple providers in one click, pair credentials via iPhone QR code or local Wi-Fi Bonjour sync, or preview immediately with **Try Demo Streams** (legal Apple HLS & Blender open-source films).
- **Parental Controls & 6 Languages:** 4-digit PIN for hidden categories and age-rated movies; full UI localization with RTL support in **English, Arabic, French, Spanish, German, and Turkish**.

---

## Project Structure

```text
OzOTV Project/
├── OzOTV/                  # Apple TV app + shared core (Library, Localization, SharedStores)
├── OzOTVTopShelf/          # tvOS Top Shelf extension
├── OzOTViOS/               # Universal iPhone & iPad app
├── OzOTVAndroid/           # Universal Android app: Phone, Tablet, Android TV & Car Infotainment (Compose + Media3)
├── Tests/                  # Standalone Swift unit suites and coverage runner
└── OzOTV Project.xcodeproj # Xcode project (SwiftPM dependency: VLCKit 4.0.0-a22)
```

## Requirements

- **Xcode** with tvOS 26.0+ and iOS 18.0+ SDKs
- **Apple TV** (tvOS 26.0+) and/or **iPhone / iPad** (iOS 18.0+)
- Swift Package Manager automatically fetches `VLCKit` (`4.0.0-a22`).

## Build & Run

Open `OzOTV Project.xcodeproj` in Xcode, select your signing team, and choose either scheme:
- **`OzOTV`** — Apple TV (includes `OzOTVTopShelf`)
- **`OzOTViOS`** — iPhone & iPad

Or build from the command line:

```bash
# tvOS Release build
xcodebuild -project "OzOTV Project.xcodeproj" -scheme OzOTV -configuration Release -destination "generic/platform=tvOS" build

# iOS / iPadOS Release build
xcodebuild -project "OzOTV Project.xcodeproj" -scheme OzOTViOS -configuration Release -destination "generic/platform=iOS" build
```

## Running Unit Tests

The standalone Swift suite runs without devices or provider credentials. It covers library and profile state, recommendation and storefront filters, scoped search and InSight, Live TV and Catch-Up, playlist and guide parsing, playback policies, Top Shelf links, handoff, and localization. Subtitle requests use offline fixtures, and Trakt tests inspect the request without sending it.

```bash
bash Tests/run.sh
bash Tests/run.sh --coverage
```

Coverage is reported for the shared Swift sources compiled by the suite. SwiftUI focus and gestures, real playback, notification delivery, and device-to-device networking still need simulator or device testing.

## OzOTV for Android (Phone, Tablet, Android TV & Car Infotainment)

`OzOTVAndroid/` is a native Kotlin + Jetpack Compose + Media3 (ExoPlayer) universal Android app (`minSdk 26`, `targetSdk 34`) supporting Android phones, tablets, Android TV / Google TV (`LEANBACK_LAUNCHER` + D-pad focus & remote controls), and car head units like BYD DiLink (auto-detecting Car Mode for Parked Safety Gate, Charging Stop Timer, and Audio-Only Drive Mode, configurable in Settings). It includes Xtream Codes & M3U playlist support, built-in legal Demo Streams, Phone QR Wi-Fi pairing, Family & Kids profiles with PIN protection, and Low Data Mode.

```bash
cd OzOTVAndroid
./gradlew testDebugUnitTest assembleRelease
```

The signed APK is generated at `OzOTVAndroid/app/build/outputs/apk/release/OzOTV-Android-v1.0.0-release.apk`.

