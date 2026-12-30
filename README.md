# OzOTV

OzOTV is a media player for Apple TV, iPhone, iPad and Android. It plays live TV, movies and series from the Xtream login or M3U playlist you get from your own TV service.

- **Apple TV, iPhone and iPad:** [get OzOTV on the App Store](https://apps.apple.com/app/id6842428128)
- **Android:** [download OzOTV](https://github.com/sakromera/OzOTV/releases/latest), then [install it](#install-on-android)

> **OzOTV is a player only.** It doesn't host, provide or sell channels, playlists or subscriptions. To look around without a TV service, choose **Try Demo Streams**.

## Install on Android

OzOTV runs on phones, tablets, TVs and car screens with Android 8.0 or newer.

1. On your device, open the [newest version](https://github.com/sakromera/OzOTV/releases/latest) and download the file that ends in **.apk**. For a TV or a car, you can also copy it over with a USB stick.
2. Open the file. If Android asks, allow your browser or file manager to install apps.
3. Open OzOTV and [set up your TV service](#set-up-your-tv-service).

**Updates:** OzOTV for Android doesn't look for new versions itself. To update, install the newer file over the old one. Don't uninstall OzOTV first, or you lose your settings, history and downloads.

**New on Android:** so far, it has only been used on a car's screen. If something doesn't work on your phone, tablet or TV, please [tell us](#get-help).

**In a car:** OzOTV doesn't stop the video when you drive off. Never watch while driving.

**Not on Android:** trailers and iCloud. To share your history and favourites with an iPhone or Apple TV, open OzOTV on both, on the same Wi-Fi and with the same provider. Then choose **Settings → Profiles & Parental → Sync Now** on the Android device.

## Set up your TV service

OzOTV calls your TV service login or playlist link a *provider*.

1. Open your provider list:
   - **Apple TV:** select the provider name next to your profile on **Home**, or go to **Settings → Providers & TV Guide → Providers**.
   - **iPhone and iPad:** tap **Connect Provider** the first time. Later, go to **Settings → Providers & TV Guide → Edit / Switch Provider**.
   - **Android:** go to **Settings → Providers & Guide**.
2. Choose **Add Provider**.
3. Enter your Xtream login or M3U link. On Apple TV, you can scan the QR code and type it on your phone instead. On Android, choose **Start QR Pairing** instead of **Add Provider** for that.
4. Choose **Save & Connect**.

You can switch, edit or remove saved providers from the same list.

**Missing or outdated titles?** Go to **Settings → Providers & TV Guide → Refresh Library Now**. On Android, it's under **Providers & Guide**.

**No TV guide on Apple TV?** It's off until you turn it on in **Settings → Providers & TV Guide → TV Guide**.

## Get help

[Open an issue](https://github.com/sakromera/OzOTV/issues) and tell us:

- which device you use, and its software version
- your OzOTV version, shown in **Settings → About & Legal**, or **About & Reset** on Android
- what you did, what happened, and any error number on screen

You need a free GitHub account to post. **Everything you post is public**, so leave out your provider's address, playlist link, username and password.

## Privacy

OzOTV has no ads or tracking and doesn't collect personal data. Read the [Privacy Policy](PRIVACY.md).

## Open-source software

**Apple TV, iPhone and iPad:** OzOTV plays video with [VLCKit](https://code.videolan.org/videolan/VLCKit) by VideoLAN, used unmodified under the [GNU LGPL 2.1](https://code.videolan.org/videolan/VLCKit/-/blob/4.0.0-a22/COPYING) or later. You can get the [source code for the version OzOTV uses (4.0.0-a22)](https://code.videolan.org/videolan/VLCKit/-/tree/4.0.0-a22).

**Android:** OzOTV uses AndroidX with Jetpack Compose and Media3, Kotlin, OkHttp, Okio, Coil, Accompanist, Guava, ZXing and JSpecify under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).
