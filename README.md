# TextLink

**Secure, real-time text sharing between Android and Windows — directly over a local Wi-Fi hotspot.**

TextLink pairs a Windows PC and an Android phone with a QR code. The PC joins the phone's hotspot; no router, internet connection, cloud account, or external server is required.

## Features

- Live, bidirectional text synchronization — no Send button.
- QR-code pairing from Windows to Android.
- AES-256-GCM encryption for transferred text.
- Persian interface with right-to-left layout.
- Selectable received text and one-tap copy.
- Android chat-style composer; Windows side-by-side text panels.
- No message history.

## Build without installing Flutter locally

GitHub Actions builds both platforms automatically whenever code is pushed to `main`. You can also start a build manually:

1. Open the **Actions** tab of this repository.
2. Select **Build TextLink**.
3. Press **Run workflow**.
4. Wait until both jobs finish successfully.
5. Open the completed workflow run and download:
   - `text-link-android-apk`
   - `text-link-windows`

The Android artifact contains the release APK. The Windows artifact contains the complete Release folder; keep all files together and run `text_link.exe`.

## Pairing and use

1. Turn on the Android phone's Wi-Fi hotspot.
2. Connect the Windows PC to that hotspot.
3. Open TextLink on Windows and allow network access through Windows Firewall when prompted.
4. Open TextLink on Android and scan the QR code shown on Windows.
5. Type in either device. Text is synchronized live.

## Local development

Install Flutter and the platform prerequisites, then run:

```bash
flutter pub get
flutter create --platforms=android,windows --project-name text_link .
flutter pub get
flutter run
```

For Android builds, the app needs camera permission to scan the pairing QR code. The CI workflow adds the required Android permissions automatically.

## Important notes

- The current CI APK is not signed with a permanent release key. Android may require uninstalling an earlier CI build before installing a newer one.
- For public distribution and seamless app updates, configure a private Android signing key using GitHub Secrets.
- TextLink is designed for trusted local networks. Pair only with a device whose QR code you trust.
