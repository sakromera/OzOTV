# Privacy Policy — OzOTV IPTV Player

**Effective Date:** December 30, 2026  
**Developer:** Sakr Omera

OzOTV IPTV Player ("OzOTV") is a standalone media player for Apple TV, iPhone, iPad, and Android (Phones, Tablets, Android TV, and Car Infotainment). Your privacy is built in by design: **OzOTV does not collect, sell, share, or track personal data.**

---

## 1. Data We Collect
**None.** OzOTV does not collect personal information, usage analytics, crash telemetry, advertising identifiers, or tracking data. There are no third-party ad SDKs or analytics SDKs in the app. On iPhone and iPad, YouTube trailers (version 2.2 and later) play in YouTube's own player, which collects some data itself. Section 5 explains what.

## 2. On-Device Storage
To provide core media player features, OzOTV stores the following data **locally on your device**:
- Provider server URLs and credentials you enter (stored in Apple Keychain on Apple devices and private app storage with backup disabled on Android).
- Cached channel/movie/series catalogs, playback progress, watch history, favourites, watch later list, hidden categories, taste profile, parental control PIN, and app preferences.
- Offline video downloads you explicitly initiate.

You can clear cached data, watch history, downloads, or provider credentials at any time inside the app's **Settings** or by deleting the app.

## 3. Optional iCloud Sync
If you enable iCloud sync on devices signed into your Apple Account, OzOTV uses Apple's private iCloud Key-Value Store to sync your watch history, favourites, watch later list, hidden categories, taste profile, and (if enabled) provider settings across your own Apple devices. This data is governed by Apple's Privacy Policy and is never accessible to the developer.

## 4. Local Network Access
When you use iPhone QR setup or local Wi-Fi transfer to configure an Apple TV, or when you sync an Android device with your iPhone or Apple TV, OzOTV communicates directly between your devices over your local Wi-Fi network (Bonjour). No data is sent to external servers during local pairing. Synced data (such as watch history, favourites and your parental PIN) is encrypted with a key made from your provider sign-in, so only devices using the same provider account can read or change it.

**QR pairing on Android:** The page that opens on your phone comes straight from your Android device. What you type there goes to that device over your Wi-Fi without encryption, so use a network you trust.

## 5. Third-Party Services & Streams
- **Your Configured Provider:** Live TV, Movies, Series, and EPG requests are sent directly from your device to the Xtream-compatible server you configure. Your use of that server is subject to your provider's privacy policy.
- **Pictures:** Posters and logos load from the addresses your provider supplies. These are often on other servers, such as TMDB's image server. Like any website, those servers see your IP address.
- **Public Metadata & Channel Logos (Apple devices):** To enrich title details and channel logos, OzOTV may send non-personal title or channel names to public metadata endpoints (such as Wikipedia, IMDb suggestion lookup, Screenwise, and `iptv-org` channel/logo lists). No user accounts, credentials, or device identifiers are sent.
- **Subtitle Search:** When you search for subtitles in the player, OzOTV sends the title, season, episode number, and subtitle language to OpenSubtitles.
- **Trailers (Apple devices, version 2.2 and later):** OzOTV for Android has no trailers.
  - **Finding one:** When you open a movie or series, OzOTV may send its IMDb ID to KinoCheck, which [keeps the request's IP address for 60 days](https://kinocheck.com/api-terms-of-use). It may also ask YouTube whether a trailer is available.
  - **Playing one from YouTube:** On iPhone and iPad, OzOTV uses YouTube API Services to play YouTube trailers in YouTube's own player, in its privacy-enhanced mode. While a trailer plays, YouTube receives your IP address, your device type, what you watch and for how long, and the playback quality. YouTube may show ads. It may also store cookies or similar data, which OzOTV deletes when you close the trailer. By playing a YouTube trailer, you agree to [YouTube's Terms of Service](https://www.youtube.com/t/terms). The [Google Privacy Policy](https://policies.google.com/privacy) explains how Google uses this information.
  - **On Apple TV:** YouTube trailers show a code that opens them on your iPhone.
  - **Other trailers:** Trailers that your provider or Demo Streams supply as a video file play directly from that server.
  - **Kids profiles:** OzOTV doesn't look up or play YouTube trailers in a Kids profile.
- **Optional Trakt.tv Scrobbling:** If you explicitly connect a Trakt.tv account in Settings, OzOTV sends watched movie/episode titles, IDs, and playback progress directly to Trakt using your Trakt account token. Disconnecting Trakt stops all reporting immediately.
- **Demo Streams:** If you choose **Try Demo Streams**, playback connects directly to public Apple HLS test streams and Blender Foundation open-source demo media hosts. On Android, the demo titles are there until you add a provider. Their pictures load from Blender's websites, and they play from Apple, the Internet Archive, Mux or Unified Streaming.

## 6. Children's Privacy
OzOTV does not knowingly collect any personal information from anyone, including children under 13. Optional on-device Parental Controls (4-digit PIN) are included to restrict hidden categories and age-rated content.

## 7. Changes to This Policy
If this Privacy Policy changes in a future update, the revised version will be posted at this URL with an updated effective date.

## 8. Contact
For privacy questions or support requests, please open an issue at:  
https://github.com/sakromera/OzOTV/issues
