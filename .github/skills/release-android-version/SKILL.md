---
name: release-android-version
description: End-to-end Android release workflow for publishing a new OzOTV Android version (Phones, Tablets, Android TV / Google TV, and Car Infotainment): version bumping, pre-release checks, unit tests, R8-minified signed APK & AAB builds, apksigner/aapt2 verification, SHA-256 checksums, and GitHub Release / Play Console publishing. Use when the user asks to release, build, package, or publish a new Android version (e.g. "release Android v2.1.0", "build Android release APK/AAB", "publish Android release").
---

# Release OzOTV Android Version (APK & AAB)

Run this workflow whenever cutting and publishing a new Android OzOTV version (`vX.Y.Z`, `versionCode = N`).

## Security & Hygiene Rules (Non-Negotiable)
- **Never commit signing or Play API secrets:** `OzOTVAndroid/ozotv-release.keystore` and `OzOTVAndroid/signing.properties` must remain gitignored (verified in `OzOTVAndroid/.gitignore`). Store Google Play service account JSON strictly outside the repo at `~/.googleplay/play-service-account.json` (`chmod 600`) and never print key contents or access tokens.
- **Never ship a debug-signed production release:** `OzOTVAndroid/app/build.gradle.kts` leaves `signingConfig = null` when `signing.properties` is missing unless `-PallowDebugReleaseSigning=true` is passed explicitly for local sideload testing. Always verify the production certificate DN (`CN=OzOTV`) via `apksigner` before publishing so upgrades replace previous installs cleanly.
- **Never publish a public GitHub Release or promote to Google Play Production without explicit user confirmation:** Build, verify, stage checksums/notes (or upload as `internal` / `draft`), and confirm with the user first.

---

## Phase 1 — Version Bump & Pre-Release Checklist

1. **Bump version in `OzOTVAndroid/app/build.gradle.kts`:**
   - Increment `versionCode` (strictly greater than every previously distributed build).
   - Set `versionName = "X.Y.Z"` (`base.archivesName` automatically produces `OzOTV-Android-vX.Y.Z-release.apk` / `.aab`).
   - Update `USER_AGENT` in `OzOTVAndroid/app/src/main/java/com/ozotv/byd/data/XtreamClient.kt` if major version changed (`OzOTV/2.0 (Android)`).
2. **Pre-release manifest, SDK & 16 KB compliance checks:**
   - Confirm `compileSdk = 36` and `targetSdk = 36` (Google Play mobile requirement; keep `platforms;android-36` and `build-tools;36.0.0` installed).
   - Confirm `androidx.graphics:graphics-path:1.0.1` + AGP `8.10+` so all 64-bit `.so` segments inside the `.aab` satisfy Google Play's **16 KB ELF page alignment** (`PT_LOAD p_align >= 16384`).
   - Confirm `android:allowBackup="false"` in `OzOTVAndroid/app/src/main/AndroidManifest.xml` (protects stored credentials & Parental PIN).
   - Confirm `android:banner="@drawable/tv_banner"` (320×180 vector TV banner, not square `ic_launcher`) and `LEANBACK_LAUNCHER` intent filter remain present.
   - Confirm `XtreamClient.sharedHttpClient` allows HTTP→HTTPS upgrades (`followSslRedirects(true)`) while explicitly blocking HTTPS→HTTP downgrades via its network interceptor.
   - Confirm `OzOTVAndroid/signing.properties` and the referenced `.keystore` exist on disk before building release artifacts.

---

## Phase 2 — Test, Build & Sign Release Artifacts (APK + AAB)

macOS does not always set a default `JAVA_HOME` for Gradle or `apksigner`—always detect or set **JDK 17** explicitly:

```bash
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
cd OzOTVAndroid
./gradlew testDebugUnitTest assembleRelease bundleRelease --no-daemon
```

Expected signed outputs:
- **Universal APK** (GitHub Releases, sideloading, BYD DiLink, Android TV):
  `OzOTVAndroid/app/build/outputs/apk/release/OzOTV-Android-v<X.Y.Z>-release.apk`
- **Android App Bundle** (Google Play Console):
  `OzOTVAndroid/app/build/outputs/bundle/release/OzOTV-Android-v<X.Y.Z>-release.aab`

**Right vs. Wrong (JDK & Gradle Pitfall):**
- **Wrong:** Running `./gradlew` or `apksigner` without `JAVA_HOME` on macOS — fails with `Unable to locate a Java Runtime`.
- **Right:** Export `JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` (or Android Studio's JBR) for both `./gradlew` and `apksigner`.

---

## Phase 3 — Verify Signature, Manifest Badging & SHA-256

Run against the newly built Release APK:

```bash
export JAVA_HOME="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT=$(ls -1d "$SDK/build-tools/"* | sort -V | tail -n 1)
APK="OzOTVAndroid/app/build/outputs/apk/release/OzOTV-Android-v<X.Y.Z>-release.apk"
AAB="OzOTVAndroid/app/build/outputs/bundle/release/OzOTV-Android-v<X.Y.Z>-release.aab"

# 1. Verify APK signature & production OzOTV certificate
"$BT/apksigner" verify --verbose --print-certs "$APK"

# 2. Verify packaged versionCode, versionName, TV banner & Leanback activity
"$BT/aapt2" dump badging "$APK" | grep -E "package:|sdkVersion:|targetSdkVersion:|application:|leanback|banner"

# 3. Compute SHA-256 checksums for release notes
ls -lh "$APK" "$AAB"
shasum -a 256 "$APK" "$AAB"
```

Confirm:
- `apksigner` reports `Verifies` with `APK Signature Scheme v2: true` and `Signer #1 certificate DN: CN=OzOTV, O=OzOTV, L=Home, C=US`.
- `aapt2 dump badging` reports the exact new `versionCode`, `versionName`, `banner='res/...'`, and `leanback-launchable-activity`.

---

## Phase 4 — Commit, Tag & Publish (Confirm Before Publishing)

1. Present the verified APK/AAB sizes, `apksigner` certificate digest, `aapt2` badging version, and SHA-256 checksums to the user, and **wait for explicit confirmation** before publishing publicly.
2. Commit Android release changes and push/tag (`v<X.Y.Z>`).
3. **Upload to Google Play Console (API v3):**
   - *First-ever publish only:* Create the app in Play Console and upload the very first `.aab` manually once (initializes `com.ozotv.android` and enrolls Play App Signing).
   - *All subsequent releases (automated via `OzOTVAndroid/scripts/upload_play.py`):*
     ```bash
     python3 OzOTVAndroid/scripts/upload_play.py \
       --aab "OzOTVAndroid/app/build/outputs/bundle/release/OzOTV-Android-v<X.Y.Z>-release.aab" \
       --track internal \
       --status draft \
       --notes "OzOTV v<X.Y.Z> release notes"
     ```
4. **Publish to GitHub Releases** (matching the multi-platform format with SHA-256 checksum table):
   ```bash
   gh release create "v<X.Y.Z>" \
     "OzOTVAndroid/app/build/outputs/apk/release/OzOTV-Android-v<X.Y.Z>-release.apk" \
     --title "OzOTV v<X.Y.Z>" \
     --notes-file /tmp/release-notes.md
   ```

---

## Learnings

- **OkHttp `followSslRedirects(false)` breaks HTTP→HTTPS upgrades:** Many IPTV providers redirect `http://` to `https://`. Keep `followSslRedirects(true)` and use a network interceptor that blocks only `request.isHttps && response.isRedirect && location.startsWith("http://")`.
- **AAPT2 daemon timeouts under heavy CPU contention:** Avoid running `./gradlew` concurrently with `xcodebuild` or multiple booted iOS/tvOS Simulators—`aapt2` can hit its 30s shutdown timeout when the Mac is saturated.
- **Keep `OzOTVAndroid/.gitignore` covering `*.keystore`, `*.jks`, and `signing.properties`** so release credentials never appear in `git status`.
