# Privacy Policy — OzOTV IPTV Player

**Effective Date:** December 3, 2026  
**Developer:** Sakr Omera

OzOTV IPTV Player ("OzOTV") is a standalone media player for Apple TV, iPhone, iPad, and Android (Phones, Tablets, Android TV, and Car Infotainment). Your privacy is built in by design: **OzOTV does not collect, sell, share, or track personal data.**

---

## 1. Data We Collect
**None.** OzOTV does not collect personal information, usage analytics, crash telemetry, advertising identifiers, or tracking data. There are no third-party ad SDKs or analytics SDKs in the app.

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

## 5. Third-Party Services & Streams
- **Your Configured Provider:** Live TV, Movies, Series, and EPG requests are sent directly from your device to the Xtream-compatible server you configure. Your use of that server is subject to your provider's privacy policy.
- **Public Metadata & Channel Logos:** To enrich title details and channel logos, OzOTV may send non-personal title or channel names to public metadata endpoints (such as Wikipedia, IMDb suggestion lookup, Screenwise, and `iptv-org` channel/logo lists). No user accounts, credentials, or device identifiers are sent.
- **Subtitle Search:** When you search for subtitles in the player, OzOTV sends the title, season, and episode number to OpenSubtitles.
- **Optional Trakt.tv Scrobbling:** If you explicitly connect a Trakt.tv account in Settings, OzOTV sends watched movie/episode titles, IDs, and playback progress directly to Trakt using your Trakt account token. Disconnecting Trakt stops all reporting immediately.
- **Demo Streams:** If you choose **Try Demo Streams**, playback connects directly to public Apple HLS test streams and Blender Foundation open-source demo media hosts.

## 6. Children's Privacy
OzOTV does not knowingly collect any personal information from anyone, including children under 13. Optional on-device Parental Controls (4-digit PIN) are included to restrict hidden categories and age-rated content.

## 7. Changes to This Policy
If this Privacy Policy changes in a future update, the revised version will be posted at this URL with an updated effective date.

## 8. Contact
For privacy questions or support requests, please open an issue at:  
https://github.com/sakromera/OzOTV/issues
