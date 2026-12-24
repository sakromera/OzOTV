---
name: release-app-version
description: End-to-end Apple App Store release workflow for publishing a new OzOTV version on tvOS (with Top Shelf) and iOS: version bumping, pre-release checks, unit/XCUITest gates, archiving, App Store Connect upload, optional screenshot capture/upload, staging metadata, and submitting to App Review. Use when the user asks to prepare, archive, upload, or submit a new Apple app version (e.g. "release v2.1.0", "submit new version to App Store", "cut an Apple release").
---

# Release OzOTV Apple App Version (tvOS & iOS App Store)

Run this workflow sequentially whenever cutting and submitting a new Apple OzOTV version (`vX.Y.Z`, build `N`).

## Security & Hygiene Rules (Non-Negotiable)
- **Never commit secrets:** Keep App Store Connect `.p8` keys strictly outside the repo at `~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8` (`chmod 600`), and never print `.p8` contents or JWT tokens.
- **Never submit to App Review without explicit user confirmation:** Always stop once builds are attached and metadata/screenshots are staged in `PREPARE_FOR_SUBMISSION`, then ask the user to confirm before firing `submitted: true`.
- **Never run concurrent `xcodebuild` commands** against the same DerivedData (causes `build.db` locks), and **never run concurrent `devicectl` installs** or `xcodebuild -destination` alongside `devicectl` (causes `RemotePairingError 1001`).

---

## Phase 1 — Version Bump & Pre-Release Checklist

1. **Bump versions in lockstep** (Top Shelf extension MUST match the tvOS host app version & build):
   - In `OzOTV Project.xcodeproj/project.xcproj`, update `MARKETING_VERSION` (`"X.Y.Z"`) and increment `CURRENT_PROJECT_VERSION` (`"N"`) across **all 5 targets**:
     - `OzOTV`
     - `OzOTVTopShelf`
     - `OzOTViOS`
     - `OzOTVUITests`
     - `OzOTViOSUITests`
2. **Pre-release metadata & guard checks:**
   - Confirm `-UITestMode` stays gated behind `#if DEBUG` (`OzOTV/UITestSupport.swift` and `OzOTV/Library.swift`).
   - Confirm `ITSAppUsesNonExemptEncryption = false` and accurate `NSLocalNetworkUsageDescription` in both `OzOTV/Info.plist` and `OzOTViOS/Info.plist`.
   - Confirm `OzOTVTopShelf/Info.plist` does **not** set `NSAllowsArbitraryLoads`.
   - Confirm `OzOTV/PrivacyInfo.xcprivacy` is bundled in both `OzOTV` and `OzOTViOS`, and `PRIVACY.md` reflects any new optional third-party integrations.
   - Confirm all literal `L10n.t(...)` / `t(...)` / `tf(...)` keys exist in all 5 non-English tables (`ar`, `fr`, `es`, `de`, `tr`) in `OzOTV/Localization.swift` with **zero duplicate keys**.
   - Confirm AppIcon opaque assets have no alpha channel (`sips -g pixelWidth -g pixelHeight -g hasAlpha` on `OzOTViOS/Assets.xcassets/AppIcon.appiconset/*.png` and `OzOTV/Assets.xcassets/AppIcon.brandassets/**/*.png`).

---

## Phase 2 — Verification Gate (Run Sequentially)

1. **Pure-Swift unit suite:**
   ```bash
   bash Tests/run.sh
   ```
2. **Apple XCUITests (tvOS + iOS Simulators):**
   ```bash
   bash Tests/run_ui.sh --all
   ```

---

## Phase 3 — Archive & Upload Apple Builds (tvOS & iOS)

1. **Archive tvOS, then iOS (sequentially)** into Xcode's default Archives directory so both also appear in **Xcode → Window → Organizer**:
   ```bash
   VERSION="X.Y.Z"
   ARCHIVE_DIR="$HOME/Library/Developer/Xcode/Archives/$(date +%Y-%m-%d)"
   mkdir -p "$ARCHIVE_DIR"

   xcodebuild archive \
     -project "OzOTV Project.xcodeproj" \
     -scheme OzOTV \
     -destination 'generic/platform=tvOS' \
     -configuration Release \
     -archivePath "$ARCHIVE_DIR/OzOTV-tvOS-v${VERSION}.xcarchive" \
     -allowProvisioningUpdates

   xcodebuild archive \
     -project "OzOTV Project.xcodeproj" \
     -scheme OzOTViOS \
     -destination 'generic/platform=iOS' \
     -configuration Release \
     -archivePath "$ARCHIVE_DIR/OzOTViOS-iOS-v${VERSION}.xcarchive" \
     -allowProvisioningUpdates
   ```
   > **Note:** `Device <DVTiPhonePlaceholder ...> is missing operatingSystemVersion` is a benign Xcode log on generic destinations—ignore it as long as `** ARCHIVE SUCCEEDED **` prints.

2. **Verify archive metadata** (`CFBundleShortVersionString`, `CFBundleVersion`, `OzOTVTopShelf.appex` match, dSYMs, `PrivacyInfo.xcprivacy`):
   ```bash
   for arch in "$ARCHIVE_DIR/OzOTV-tvOS-v${VERSION}.xcarchive" "$ARCHIVE_DIR/OzOTViOS-iOS-v${VERSION}.xcarchive"; do
     /usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleIdentifier" "$arch/Info.plist"
     /usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleShortVersionString" "$arch/Info.plist"
     /usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" "$arch/Info.plist"
     ls -1 "$arch/dSYMs"
     find "$arch/Products/Applications" -name "PrivacyInfo.xcprivacy" -maxdepth 3
   done
   ```

3. **Upload both archives to App Store Connect** via a temporary plist (delete it right after):
   ```bash
   cat > /tmp/ozotv-export-options.plist <<'EOF'
   <?xml version="1.0" encoding="UTF-8"?>
   <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
   <plist version="1.0">
   <dict>
     <key>destination</key><string>upload</string>
     <key>manageAppVersionAndBuildNumber</key><false/>
     <key>method</key><string>app-store-connect</string>
     <key>signingStyle</key><string>automatic</string>
     <key>teamID</key><string>9Q6Y4549ZF</string>
     <key>uploadSymbols</key><true/>
   </dict>
   </plist>
   EOF

   # Prefer Xcode's signed-in Account Holder session (or an Admin API key with Cloud Managed Distribution access)
   xcodebuild -exportArchive \
     -archivePath "$ARCHIVE_DIR/OzOTV-tvOS-v${VERSION}.xcarchive" \
     -exportOptionsPlist /tmp/ozotv-export-options.plist \
     -allowProvisioningUpdates

   xcodebuild -exportArchive \
     -archivePath "$ARCHIVE_DIR/OzOTViOS-iOS-v${VERSION}.xcarchive" \
     -exportOptionsPlist /tmp/ozotv-export-options.plist \
     -allowProvisioningUpdates

   rm -f /tmp/ozotv-export-options.plist
   ```

   **Right vs. Wrong (Cloud Signing Pitfall):**
   - **Wrong:** Passing an App Manager/Developer API key with `-authenticationKeyPath` to `xcodebuild -exportArchive` — fails with `Cloud signing permission error` and misses auto-enabling capabilities like iCloud on Store profiles.
   - **Right:** Use Xcode's signed-in Account Holder session (no `-authenticationKey*` flags) or an **Admin** API key with Cloud Managed Distribution permission for `exportArchive`, then use the App Store Connect REST API key for metadata/screenshots/submission.

---

## Phase 4 — Stage App Store Connect Versions & Metadata (REST API)

Require an App Store Connect API key stored at `~/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8` (ask the user for `ASC_KEY_ID` and `ASC_ISSUER_ID` if not in environment; app bundle ID is `com.sakromera.ozotv.tvapp2026`).

Sign an ES256 JWT in memory with `openssl dgst -sha256 -sign` (converting ASN.1 DER `(r, s)` to 64-byte raw `r || s`) and call `https://api.appstoreconnect.apple.com`:
1. Look up the app ID via `GET /v1/apps?filter[bundleId]=com.sakromera.ozotv.tvapp2026`.
2. For each platform in `("TV_OS", "IOS")`:
   - Check `GET /v1/apps/{appId}/appStoreVersions?filter[platform]={platform}&filter[versionString]={version}`; create via `POST /v1/appStoreVersions` (`releaseType: "AFTER_APPROVAL"`) if missing.
   - Update `whatsNew` on each localization via `PATCH /v1/appStoreVersionLocalizations/{locId}`.
   - Update App Review Notes via `PATCH /v1/appStoreReviewDetails/{id}` (`demoAccountRequired: false`, Demo Streams instructions + ATS HTTP-stream justification).
   - Poll `GET /v1/builds?filter[app]={appId}&sort=-uploadedDate&limit=10&include=preReleaseVersion` until `platform`, `preReleaseVersion.version == version`, `build.version == buildNumber`, and `processingState == "VALID"`.
   - Attach the valid build via `PATCH /v1/appStoreVersions/{versionId}/relationships/build`.

---

## Phase 5 — Optional Screenshot Refresh (When Major UI Changes Ship)

Only refresh screenshots when layout or features visibly changed (avoids App Review Guideline 2.3.3 rejections, e.g. removing a feature or revamping Settings/Player).

- **Existing App Store Connect sets:**
  - `APP_APPLE_TV` (`1920×1080`) — Apple TV 4K (at 1080p) Simulator
  - `APP_IPHONE_61` (`1206×2622`) — iPhone Pro Simulator
  - `APP_IPAD_PRO_3GEN_129` (`2064×2752`) — iPad Pro 13-inch Simulator
- **Boot one simulator at a time** (shut down idle simulators first so macOS iCloud `~/Documents` File Provider doesn't time out `actool`).
- Capture `01-Home.png`, `02-MovieDetails.png`, `03-SeriesDetails.png`, `04-Player.png`, `05-Settings.png` into `/tmp/ozotv-screenshots/{tvos,iphone,ipad}` using **Demo Streams** (`Big Buck Bunny` Mux HLS renders a bright video frame in ~2 s; avoid slow `archive.org` streams for `04-Player.png`).
- Verify every PNG's dimensions and `alpha=no` with `sips`, delete any temporary capture test files before committing, and clean up `/tmp/ozotv-screenshots` after upload.
- Upload via the 3-step App Store Connect API flow per set:
  1. `DELETE /v1/appScreenshots/{oldId}` for old screenshots in the set.
  2. `POST /v1/appScreenshots` (reserve) → `PUT` each `uploadOperations` byte range → `PATCH /v1/appScreenshots/{id}` (`sourceFileChecksum: md5`, `uploaded: true`).
  3. `PATCH /v1/appScreenshotSets/{setId}/relationships/appScreenshots` with the ordered IDs.

---

## Phase 6 — User Confirmation Gate → Submit to App Review & Tag

1. Present a concise status table of both staged versions (`TV_OS` & `IOS`: version/build, attached `VALID` build IDs, What's New, Review Notes, and screenshot counts) and **wait for explicit user confirmation**.
2. Once confirmed, submit each platform via:
   - `POST /v1/reviewSubmissions` (`platform`, `app`)
   - `POST /v1/reviewSubmissionItems` (`reviewSubmission`, `appStoreVersion`)
   - `PATCH /v1/reviewSubmissions/{id}` (`submitted: true`)
   - Verify `GET /v1/appStoreVersions/{versionId}` returns `appStoreState == "WAITING_FOR_REVIEW"`.
3. Optionally install Release builds sequentially onto physical devices (`sleep 2` between `xcrun devicectl device install app` calls) and commit + tag `v<X.Y.Z>`.
   - **OzOTV devices:** `Sakr iPhone` for iOS; `Living Room`, `Bedroom`, and `Office Roof` for tvOS. "Phone" or "all iPhones" means `Sakr iPhone` only.
   - **Never install on the iPhone 15 Pro** (listed as just `iPhone` by `xcrun devicectl list devices`). It is paired with this Mac but is not an OzOTV device.

---

## Learnings

- **Booting 3 simulators simultaneously on an iCloud-synced `~/Documents` workspace** can stall macOS `fileproviderd` and cause `actool` / `Tests/run_ui.sh` to return `Operation timed out`. Keep only one simulator booted at a time during test or screenshot runs.
- **Concurrent `devicectl` or `xcodebuild -destination id=...` commands** collide on CoreDevice's Wi-Fi tunnel listener (`RemotePairingError 1001`). Always run builds first, then install to physical devices one by one with a short pause.
- **iPad `NavigationSplitView` screenshot automation:** `Big Buck Bunny` appears on Home (`Up Next`) and in `Movies → Open Cinema`; wait for `ios.movie.card.demo-movie-bbb` to exist before querying `allElementsBoundByIndex`, and verify the `Play`/`Resume` button appears before capturing `02-MovieDetails.png`.
- **Public Support & Privacy docs with private source repos:** GitHub Free returns `HTTP 422` when enabling GitHub Pages on a private repo. Host public Support and Privacy Policy pages in the shared public repo `sakromera/sakromera.github.io` under `/<app>/` (`https://sakromera.github.io/<app>/` and `.../privacy.html`), commit with the GitHub noreply email (`<uid>+sakromera@users.noreply.github.com`), and delete duplicate `docs/` folders from private app repos to prevent drift.
- **New v1.0 app record & 2026 compliance limits:** Apple's REST API has no `POST /v1/apps` endpoint (create new app records once in App Store Connect or Xcode Organizer). For v1.0 releases, populate `contentRightsDeclaration`, `primaryCategory`, all 2026 `ageRatingDeclarations` fields (copy schema from an approved app on the account), `appPriceSchedules` (Free = `"0.0"`), `v2/appAvailabilities` (all 175 territories), and `appStoreReviewDetails` via API. Three items remain web-only: **App Privacy** (must click **Publish**, not just Save), 2026 App Information compliance forms (`SECURITYASF395E`, `AIGENERATEFD1DE`), and EU DSA trader status—open `https://appstoreconnect.apple.com/apps/{appId}/distribution/{privacy,info}` directly in the user's browser.
- **Stray `reviewSubmission` screenshot conflict:** Uploading screenshots via API or retrying a blocked submission can leave screenshots attached to a `platform: null` draft `reviewSubmission`, triggering `"1 or more screenshots are already included in another submission"` in App Store Connect. Fix by querying `GET /v1/apps/{appId}/reviewSubmissions?include=items` and calling `DELETE /v1/reviewSubmissionItems/{itemId}` on each stray item (keeps screenshots intact on the version).
- **macOS `APP_DESKTOP` screenshots (`2880×1800` opaque RGB):** SwiftUI `ImageRenderer` replaces AppKit-backed `Toggle(.switch)` and `Link` controls with yellow placeholders. Render the real `ContentView` in an `NSHostingView` inside an `NSWindow` with `.environment(\.controlActiveState, .key)` using `cacheDisplay(in:to:)`, flatten into an opaque `CGImageAlphaInfo.noneSkipLast` sRGB bitmap (`hasAlpha: no`), and visually inspect before upload.
- **macOS AppIcon asset catalog:** Always place `AppIcon.appiconset` (all 10 macOS sizes) inside `Assets.xcassets/` with `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon` so Xcode generates both `Assets.car` and `AppIcon.icns` cleanly for App Store validation.
