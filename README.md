<p align="center">
  <img src="assets/preview/brisk_banner.png" alt="Brisk — Cross-platform Matrix client for macOS, Windows, and Android" width="100%" />
</p>

<p align="center">
  A fast, private Matrix client for <strong>macOS</strong>, <strong>Windows</strong>, and <strong>Android</strong> built with <strong>Flutter</strong>, the <strong>Rust <code>matrix-sdk</code></strong>, and <strong>WebRTC</strong>.<br />
  End-to-end encrypted messaging, bilingual EN / FA RTL support, voice &amp; video calls with screen sharing, cloud Saved Messages, and a built-in Conduit admin console.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/platform-macOS%20%7C%20Windows%20%7C%20Android-0E1727?style=flat-square&labelColor=0B111B&color=1554DF" alt="Platforms: macOS, Windows, Android" />
  <img src="https://img.shields.io/badge/UI-Flutter-0E1727?style=flat-square&labelColor=0B111B&color=0369A1" alt="Built with Flutter" />
  <img src="https://img.shields.io/badge/core-Rust%20matrix--sdk-0E1727?style=flat-square&labelColor=0B111B&color=15803D" alt="Powered by Rust matrix-sdk" />
  <img src="https://img.shields.io/badge/calls-WebRTC-0E1727?style=flat-square&labelColor=0B111B&color=4338CA" alt="WebRTC calls and screen sharing" />
  <img src="https://img.shields.io/badge/version-v1.3.0-0E1727?style=flat-square&labelColor=0B111B&color=334155" alt="Version v1.3.0" />
</p>

---

## Screenshots

<p align="center">
  <img src="assets/preview/screenshot_chat.png" alt="Brisk desktop chat workspace in dark mode with bilingual English and Persian messages" width="100%" />
</p>

| Settings &amp; Security (Porcelain Light) | Mobile Chat (Dark Mode) |
| :---: | :---: |
| <img src="assets/preview/screenshot_settings.png" alt="Brisk redesigned Settings showing Privacy & Security, key backup, and active sessions" width="100%" /> | <img src="assets/preview/screenshot_mobile.png" alt="Brisk mobile chat view with bilingual English and Persian bubbles" width="240" /> |

*All screenshots are rendered directly from the Brisk UI using placeholder accounts and documentation IPs.*

---

## Features

### Redesigned UI & Bilingual EN / FA RTL
- **Calm, zero-blur design system**: crisp desktop, tablet, and mobile layouts built on four curated themes (`Carbon Slate`, `Deep Graphite`, `Warm Porcelain`, `Porcelain`) and six accent colors (`Cobalt`, `Glacier`, `Emerald`, `Amber`, `Crimson`, `Indigo`).
- **True bilingual localization**: full English and Persian interfaces with automatic per-message bidi/RTL detection, bundled `Vazirmatn` typography, and mirrored layouts that keep outgoing bubbles on the right and incoming bubbles on the left in both languages.
- **Dedicated Settings workspace**: searchable split-view settings covering Account &amp; Profile, Privacy &amp; Security, Appearance &amp; Language, Notifications &amp; Sounds, Chat &amp; Calls, Data &amp; Storage, About Brisk, and quick access to the Admin Console.

### End-to-End Encryption & Security
- **Audited Rust `matrix-sdk` core**: SQLite state and crypto stores encrypted with OS Keychain/Keystore-backed passphrases (`flutter_secure_storage`).
- **Key backup &amp; recovery**: cross-signing status, server-side key backup with key rotation (generating a fresh recovery key and invalidating old keys), recovery key restore (including space-separated Base58 keys), and encrypted Megolm room-key export/import.
- **Session management**: inspect, rename, and revoke active devices from Privacy &amp; Security, with safety checks before signing out.
- **SHA-256 verified auto-updates**: automatically detects new GitHub Releases, downloads matching platform installers in the background with SHA-256 verification, shows formatted release notes, and notifies you to restart to install (or opens the Android package installer).
- **Zero telemetry**: no analytics, ads, or third-party tracking. TURN credentials are fetched dynamically from your homeserver at runtime.

### Messaging, Cloud Saved Messages & Emoji
- **Full Matrix messaging**: DMs, groups, invites, replies, inline edits, reactions, forwarding, pins, drafts, read receipts, typing indicators, presence, code blocks with one-tap copy, and multi-select actions.
- **Unencrypted-room warnings**: clear indicators in both the chat list and room header whenever a conversation is not end-to-end encrypted.
- **Cloud Saved Messages**: a private per-account Matrix workspace that syncs across devices with encrypted notes, `#tags` with instant filtering, link previews, media/files, code snippets, checklists, reminders, and pinned items.
- **Rich media handling**: drag-and-drop or clipboard paste, compressed quick send vs. uncompressed file upload, album grouping, upload progress with cancel, built-in photo/video editor, gallery lightbox, and Save As / Save to Downloads.
- **Unicode 16.0 CLDR Emoji**: keyboard-order emoji catalog powered by Microsoft Fluent 3D emoji artwork on Windows and Android, native system emoji on Apple platforms, and zero-jump keyboard-to-drawer switching.

### Purposeful Motion & Accessibility
- **Quiet, fast transitions**: calligraphic ribbon logo reveal masked over the exact Brisk vector mark (never delays startup), directional chat switching, smooth side-panel expansion, animated delivery ticks (`clock → tick → double tick`), message arrival lifts gated to new events, and calm accent wash highlights when jumping to pins, replies, or tags.
- **Reduce-motion contract**: respects both the OS `disableAnimations` accessibility flag and the in-app toggle, snapping transitions to static equivalents when disabled.
- **Low-end hardware friendly**: compositor-only animations with zero blur transitions (`BackdropFilter`) for steady 60 fps on mobile.

### Voice, Video Calls & Screen Sharing
- **1:1 voice &amp; video calls** over WebRTC (`m.call.*` signaling) with homeserver-provided TURN credentials, H.264 preference, and `MAINTAIN_RESOLUTION` degradation policy.
- **Screen sharing &amp; flexible stage layouts**: desktop and Android screen sharing (`MediaProjection` foreground service), dual-track camera + screen streams (with single-track fallback), tiled grid and presenter filmstrip layouts, multi-pin, drag/resize controls, live reactions, and Recent Calls history.
- **macOS floating mini call window**: frameless, resizable `NSPanel` visible across Spaces and full-screen apps with zero-copy `AVSampleBufferDisplayLayer` GPU video rendering and a mirrored local PiP tile.
- **Original synthesized audio**: custom acoustic notification chimes, ringtones, and gentle ringback tones.

### Multi-Account, App Lock & Icons
- **Multi-account spaces**: isolated per-account storage, instant switching, and background sync notifications that clearly label the receiving account.
- **App Lock**: PIN unlock on mobile, lock screen with passcode and Touch ID on macOS, idle auto-lock, and masked notification previews while locked.
- **6 cross-platform app icons**: choose from `Midnight`, `Daylight`, `Cobalt`, `Slate`, `Ocean`, or `Mono` across macOS (plus `Brisk.icon`), Windows, and Android.

### Conduit Admin Console
- Graphical dashboard for Conduit admin rooms with a clean `Console | Chat | Bot` switcher, overview KPIs, server memory charts, user/room/federation inspection, quick actions, and destructive-command warnings.

---

## Releases & Installers

Automated GitHub Actions workflows build signed/versioned release artifacts and publish SHA-256 checksums for every `v*` tag:

| Platform | Artifact | Notes |
| --- | --- | --- |
| **macOS (arm64)** | `Brisk-macOS-arm64-vX.Y.Z.dmg` | Drag **Brisk.app** into `/Applications` (macOS 12+) |
| **Windows (x64 Installer)** | `Brisk-Windows-x64-Setup-vX.Y.Z.exe` | Standard Inno Setup installer (Windows 10/11 x64) |
| **Windows (x64 Portable)** | `Brisk-Windows-x64-vX.Y.Z.zip` | Extract and run without installation (Windows 10/11 x64) |
| **Android (arm64)** | `Brisk-Android-arm64-vX.Y.Z.apk` | Direct APK install for `arm64-v8a` (Android 12–16) |

Every artifact is accompanied by a matching `.sha256` file so you can verify integrity before installing.

*iOS and Linux support are planned.*

---

## Build from Source

### Prerequisites
- Flutter SDK (`>= 3.14` Dart SDK)
- Rust toolchain (`rustup`, `cargo`)
- A standard Matrix homeserver (such as Conduit, Synapse, or Tuwunel), optionally paired with `coturn` for TURN relay calls

### Fetch Dependencies & Run Tests

```bash
flutter pub get
flutter test
```

### macOS (arm64)

```bash
cargo build --manifest-path rust/Cargo.toml --release --target aarch64-apple-darwin
flutter build macos --release
```

Copy `rust/target/aarch64-apple-darwin/release/libbrisk_matrix_core.dylib` into `Brisk.app/Contents/Frameworks/` and sign the app bundle.

### Windows (x64)

```powershell
cargo build --manifest-path rust/Cargo.toml --release --target x86_64-pc-windows-msvc
flutter build windows --release
```

Place `rust/target/x86_64-pc-windows-msvc/release/brisk_matrix_core.dll` alongside `brisk.exe` in `build/windows/x64/runner/Release/`.

### Android (arm64-v8a)

Requires the Android SDK/NDK and [`cargo-ndk`](https://github.com/bbqsrc/cargo-ndk):

```bash
cd rust
cargo ndk -t arm64-v8a --platform 24 -o ../android/app/src/main/jniLibs build --release
cd ..
flutter build apk --release --target-platform android-arm64
```

---

## Architecture

```text
.
├── assets/
│   ├── icons/          # 6 cross-platform app icons (Midnight, Daylight, Cobalt, Slate, Ocean, Mono)
│   ├── logo/           # Brisk SVG & PNG brand marks
│   ├── onboarding/     # Onboarding artwork
│   ├── preview/        # README hero banner and screenshots
│   └── sounds/         # Original synthesized notification & call WAV audio
├── lib/
│   ├── core/           # Themes, wallpapers, localization, bidi, emoji catalog, admin parser
│   ├── platform/       # Keychain/Keystore, notifications, sounds, mini window, file save
│   ├── services/       # Rust Matrix bridge, WebRTC calls, presence, app lock, Saved Messages helpers
│   ├── state/          # AppController state & multi-account lifecycle
│   ├── src/rust/       # flutter_rust_bridge generated Dart bindings
│   └── ui/             # Adaptive desktop/mobile shell, timeline, Settings, Admin Console, motion
├── android/            # Android native shell, MediaProjection FGS, BiometricPrompt
├── macos/              # Runner window, AVSampleBuffer mini panel, Brisk.icon
├── windows/            # Win32 dark-mode runner, tray notifications, sound & icon
├── rust/               # Rust Matrix core crate (matrix-sdk + matrix-sdk-ui + tokio)
├── .github/workflows/  # CI (analyze/test) and Release (macOS, Windows, Android)
└── test/               # Unit and widget tests
```

---

## Credits & Third-Party Licenses

See [`LICENSES.md`](LICENSES.md) for the full dependency and SPDX license inventory. Key bundled assets and licenses:

- **Brisk Rust Core (`brisk_matrix_core`)**: `Apache-2.0`
- **Vazirmatn** (Persian/Arabic UI typeface): `OFL-1.1` — `rastikerdar/vazirmatn`
- **Microsoft Fluent UI Emoji** (3D emoji assets on non-Apple platforms): `MIT` — [`microsoft/fluentui-emoji`](https://github.com/microsoft/fluentui-emoji)
- **Unicode Emoji 16.0 CLDR Ordering Data**: `Unicode-3.0` — [`unicode.org/Public/emoji/16.0/`](https://unicode.org/Public/emoji/16.0/emoji-test.txt)
- **Notification Tones & Ringtones**: original synthesized PCM audio documented in [`assets/sounds/CREDITS.txt`](assets/sounds/CREDITS.txt)

---

## Notes
- **Homeserver URL**: Brisk works with any standard Matrix homeserver. Enter your own server URL (for example `https://matrix.example.org`) on the sign-in screen.
- **License**: The `brisk_matrix_core` Rust crate is licensed under `Apache-2.0`. Check the repository root for the latest project license notice.
