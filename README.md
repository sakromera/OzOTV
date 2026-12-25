# OzOTV

Native SwiftUI media player for **Apple TV (tvOS)**, **iPhone**, and **iPad (iOS/iPadOS)** powered by **VLCKit 4** (`4.0.0-a22`) for Xtream-compatible playlists and standard HLS/MP4 streams.

> **Disclaimer:** OzOTV is a media player only. It does not host, provide, or sell channels, playlists, or subscriptions. Users supply their own provider credentials or use the built-in legal public demo streams.

---

## Features

### Playback & Player Controls
- **YouTube-style player controls** on Apple TV and iPhone/iPad, with a seek bar, chapter markers, and an on-demand **Episodes / Channels** drawer in fullscreen.
- **Responsive tvOS scrubbing:** Continuous Siri Remote trackpad pan with velocity scaling plus duration-aware accelerated D-pad scrubbing, live delta tooltip, and idle Left/Right quick-skip.
- **iPhone & iPad watch page:** Video plays above the details, episode list, or programme guide. Rotate your device naturally to enter or exit fullscreen, or use reversible vertical swipes with live drag feedback (swipe up on inline video for fullscreen, swipe down in fullscreen to return inline, swipe down inline to close). Picture in Picture is available from its dedicated button and restores your prior layout on return. Instant single-tap HUD on Live TV, double-tap to seek and hold for 2× on VOD, plus AirPlay and Screen Lock in Player Options.
- **Lean Cinema Options & Broadcast Tuning:** Sleep Timer, Playback Speed (`0.5×–2×`), Audio Delay (`±50ms`), Subtitle Delay (`±100ms`), Subtitle Size/Color/Background, Aspect Ratio, multi-track Audio & Subtitle switching with auto-remembered languages, External Subtitle search (OpenSubtitles) & `.srt`/`.vtt` side-loading, Broadcast Deinterlace (`Auto`/`Off`/`Yadif 2x`), Audio Loudness Normalization & Boost (`100%–200%`), Software Decoder fallback, and live **Stream Diagnostics ("Stats for Nerds")**.
- **Send to Apple TV (Bonjour Handoff):** Push the currently playing Live channel, Movie, or Episode (at its exact timestamp) from iPhone/iPad straight to Apple TV over local Wi-Fi for native VLCKit 4K playback.
- **TV Guide Grid, Catch-Up TV & Program Reminders:** Full horizontal EPG timeline, Xtream/M3U Catch-Up timeshift replay for past programs, and iOS local notification reminders (`5m` before start).
- **M3U / M3U8 Playlists & Smart XMLTV EPG Auto-Linker:** Connect either Xtream Codes accounts or M3U/M3U8 playlist URLs / local `.m3u` files with custom `.xml` / `.xml.gz` XMLTV feeds (disk-streamed decompression) or selectable regional public EPG packs (`epgshare01` / `open-epg` / `epg.pw`), normalized channel fingerprinting, 12-hour disk caching, sibling-stream & iCloud-synced manual overrides, global + per-channel EPG time-shift offsets, live/upcoming EPG program search with VOD **On-Demand** cross-links, **Live Sports / Movies On TV Right Now** shelves, Catch-Up **Start Over** (from the current programme's Guide menu on Apple TV), and tvOS kickoff alerts.
- **Custom Channel Lists, Pinned Categories & Instant Zapping:** Organize and reorder custom Live TV folders, reorder Favourites, pin categories to the top, and jump back instantly with **Last Channel Recall**.
- **Multi-User & Kids Profiles:** Separate Watch History, Favourites, Watch Later, Custom Lists, and age limits per profile (with Parental PIN protection when exiting Kids Mode), plus optional **Trakt.tv** scrobbling and iOS **Siri App Intents + Spotlight** search.
- **Chapter Navigation & Auto-Play Next:** Automatic chapter jump buttons & jump list when offered by the stream, plus clean end-of-episode auto-advance without intrusive credits popups.
- **Smart Auto-Reconnect:** Quiet exponential-backoff reconnect (`1.5s → 3s → 6s`) on unexpected drops with a fallback **Retry** button. On Apple TV, pausing or choosing **Go Live** cancels a pending retry without blocking later retries.
- **Playback Doctor on Apple TV:** Open **Player Options → Playback Doctor** to see the selected audio track, output type, played/lost audio buffers, reconnects, and time to the first displayed picture. It stays on the device and does not display a provider URL or credentials.
- **Live Rewind prototype:** The local buffer keeps independently decodable MPEG-TS segments supplied by a caller within byte and time limits and exports a local HLS playlist. A synthetic clip passed an offline seek test. The prototype does not capture provider streams or enable recording in the app.
- **Low Data Mode (Auto-Switch):** `Off` / `Auto (Cellular / System)` / `Always On` — automatically plays lower-quality `SD`/`LOW`/`HD` sibling streams when available, caps adaptive HLS streams (`480p`), disables automatic background refreshes, and lets you toggle **Full Quality** per stream in Player Options.

### Library, Discovery & Sync
- **Instant Disk Library Cache:** Account-scoped local cache with configurable auto-refresh (`24h`, `72h`, manual) and instant startup.
- **Scoped Search:** Dedicated scoped search button & screen across Home (`All Titles`), Live TV, Movies, and Series.
- **Live TV on Apple TV:** **All Channels** opens without fetching schedules. Moving focus updates the channel card without tuning. Press **Select** to watch and **Back** to return to the same channel and filter. **TV Guide**, when enabled, loads schedules on demand and offers reminders and available Catch-Up. Live playback keeps the live-edge **Go Live** controls without displaying programme titles.
- **Continue Watching, Watch Later, Favourites & Top Shelf:** Resume VOD playback across sessions, queue titles in **Watch Later** (shown below Continue Watching on Home and as its own Apple TV **Top Shelf** row alongside Continue Watching & Favourites), and sync via iCloud Key-Value storage across devices.
- **Apple TV Home:** **Resume** goes straight to the last available title, or **Watch Live** opens the channel list. Optional **Discover** and **Tonight** actions live on Home, not in the permanent menu. The top navigation stays separate from browsing content.
- **iPhone & iPad Home:** Up Next shows only titles the app can display. If there is no activity yet, Home shows where to start browsing or how to reload an empty library.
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

## Managing Providers

A provider is the Xtream login or M3U playlist you get from your TV service. In provider settings, choose **Add Provider** to enter or review imported details, then **Save & Connect** to make it active. To change a saved entry, choose **Edit** on its row; **Use** switches to that provider without editing it. **Remove** shows what will be deleted and what happens if that provider is active. You can try Demo Streams without a provider.

On Apple TV, select the provider name next to your profile on **Home**, or open **Settings → Providers**. Select a saved provider to open its actions within its highlighted card. **Add Provider** opens one sheet: scan the QR with your phone to send a server login or playlist link, enter it on Apple TV, or copy it from OzOTV on another device. Review and connect from that same sheet. Name and TV guide settings are optional; iCloud and Wi-Fi sharing are under **Sync & Devices**.

When you exit Demo on Apple TV with a saved provider, OzOTV keeps Demo available until that provider’s catalog is ready. To remove an Apple TV profile, press and hold Select on its card and confirm the named profile.

On Apple TV, **Settings → Provider & Library → TV Guide for This Provider** is off by default. It is saved separately for each provider on that Apple TV. When enabled, Live offers **TV Guide** and **Guide Sources** lets you select optional public feeds. An explicitly configured XMLTV feed takes priority; otherwise the app uses the provider or the playlist’s embedded feed. Public feeds only supplement the main guide. OzOTV uses exact channel IDs or explicit channel matches, not guesses based on names or regions. Manual matches made in Guide stay with that provider. Turning Guide off leaves playback and existing reminders intact.

Long XMLTV feeds keep what is airing and coming up soon, plus recent Catch-Up listings. The guide still keeps a bounded number of programmes per channel.
On Apple TV, **TV Guide → Matchday** groups matching live broadcasts and shows alternative feeds. Available sports replays are listed by time without programme titles, summaries, or scores. Matchday uses the schedules already loaded in Guide; it does not fetch every channel separately.

When switching on Apple TV, the confirmation shows the current and new provider and calls out downloads or reminders that will be cancelled. After switching, the active provider’s card shows the result instead of opening another popup. Choose **Review all changes** for the full summary.

Favourites and watch history remain saved even when a refresh or provider switch returns a partial catalog. Missing titles are marked **Unavailable** in the saved lists and can be played again when they return to the catalog. Completed downloads remain playable offline.

On Apple TV, if the episode list cannot load and shows an HTTP status, note the number when reporting the issue. You do not need to share the provider address or sign-in details.
If the provider returns HTTP 429, OzOTV pauses episode-list requests for that provider until the time shown (one minute if the provider does not give a wait time). Reopen the series after that time. Home and Top Shelf can enrich series artwork and basic information without requesting episode lists.

Display names can repeat; the connection identifies the provider. Equivalent saved records are combined on upgrade. HTTP and HTTPS are kept separate, as are different logins or case-sensitive playlist links.

## Running Unit Tests

The standalone Swift suite runs without devices or provider credentials. It covers library and profile state, recommendation and storefront filters, scoped search and InSight, Live TV and Catch-Up, playlist and guide parsing, playback policies, Top Shelf links, handoff, and localization. Subtitle requests use offline fixtures, and Trakt tests inspect the request without sending it.

```bash
bash Tests/run.sh
bash Tests/run.sh --coverage
```

The standard run uses an incremental SwiftPM build; the first run in a checkout
builds the test harness, and later runs reuse it. UI-test DerivedData is
persistent and isolated per checkout. See [CONTRIBUTING.md](./CONTRIBUTING.md)
for the parallel-work and device-testing workflow.

Coverage is reported for the shared Swift sources compiled by the suite. SwiftUI focus and gestures, real playback, notification delivery, and device-to-device networking still need simulator or device testing.

## OzOTV for Android (Phone, Tablet, Android TV & Car Infotainment)

`OzOTVAndroid/` is a native Kotlin + Jetpack Compose + Media3 (ExoPlayer) universal Android app (`minSdk 26`, `targetSdk 36`) supporting Android phones, tablets, Android TV / Google TV (`LEANBACK_LAUNCHER` + D-pad focus & remote controls), and car head units like BYD DiLink (auto-detecting Car Mode for Parked Safety Gate, Charging Stop Timer, and Audio-Only Drive Mode, configurable in Settings). It includes Xtream Codes & M3U playlist support, built-in legal Demo Streams, Phone QR Wi-Fi pairing, Family & Kids profiles with PIN protection, and Low Data Mode. It shares most features with the Apple apps: Up Next with new episodes, downloads, Discover, TV guide with catch-up and reminders, channel lists, subtitle search, Trakt, and six languages.

- **BYD video safety:** Video and automatic Picture in Picture are available only in verified Park. DiLink 5 reports gear through a BYD-authorized read-only interface. Where BYD withholds it, OzOTV asks the companion OzO Assist app, which answers only apps signed with OzOTV's release key. Without a gear reading from the last 0.75 seconds, OzOTV keeps video off. **Automatic audio-only while driving** keeps audio playing; turning it off pauses playback instead.
- **Sync with iPhone and Apple TV:** The Android app exchanges profiles, Up Next, watched episodes, favourites, lists, and settings with Apple devices that have OzOTV open on the same Wi-Fi and use the same provider. It doesn't use iCloud. Wi-Fi sync, including between Apple devices, is encrypted with a key made from the provider sign-in. Devices running a version without this encryption don't sync over Wi-Fi with newer ones until they're updated. `OzOTVAndroid/scripts/check_sync_with_apple.sh` checks the format against the Apple code; run it after changing either side.
- **Translations:** Android reuses the Apple translations. After adding text, add missing entries to `OzOTVAndroid/l10n/android_strings.json` and run `python3 OzOTVAndroid/scripts/generate_l10n.py`.
- **Live playback:** If an unrecognized live response may be HLS, OzOTV tries it once with the HLS player. Provider refusals such as HTTP 403 are reported separately.

```bash
cd OzOTVAndroid
./gradlew testDebugUnitTest assembleRelease
```

The signed APK is generated at `OzOTVAndroid/app/build/outputs/apk/release/OzOTV-Android-v<version>-release.apk`.

