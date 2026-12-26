<p align="center">
  <img src="assets/preview/brisk_banner.png" alt="Brisk — Lightweight, native Matrix client for macOS" width="100%" />
</p>

<p align="center">
  A fast, lightweight Matrix client for macOS built with <strong>Flutter</strong>, the <strong>Rust <code>matrix-sdk</code></strong>, and <strong>WebRTC</strong>.<br />
  End-to-end encrypted messaging, hardware-accelerated video calls, native macOS notifications, and a graphical Conduit admin console.
</p>

---

## Screenshots

<p align="center">
  <img src="assets/preview/screenshot_chat.png" alt="Brisk desktop chat workspace" width="100%" />
</p>

| Conduit Admin Console | Appearance & Liquid Glass Icons |
| :---: | :---: |
| <img src="assets/preview/screenshot_admin.png" alt="Brisk Conduit Admin Console" /> | <img src="assets/preview/screenshot_settings.png" alt="Brisk Appearance and Liquid Glass app icon picker" /> |

*Screenshots are rendered directly from the Brisk UI using placeholder accounts and data.*

---

## Features

### Messaging & Organization
- **Three-column desktop layout**: folder rail, searchable chat list with pinned chats & unread badges, message timeline with wallpapers, and collapsible info/expression panel.
- **Full Matrix messaging**: DMs, groups, invites, replies, inline editing, reactions, forwarding, pins, drafts, read receipts, typing indicators, presence, and multi-select actions.
- **Media & albums**: drag-and-drop or clipboard paste, quick send vs. uncompressed file upload, album grouping, upload progress ring with cancel, built-in photo/video editor, full-screen gallery lightbox with keyboard navigation, and Save As / Save to Downloads.
- **Saved Messages**: dedicated chat-style personal workspace isolated per account with links, media/files, code snippets, checklists, tags, reminders, inline editing, and delete confirmations.
- **Bilingual EN / FA**: full English and Persian localization with automatic per-message bidi/RTL detection.
- **Multi-account**: isolated account spaces with cached switching, active-session management, and lightweight background sync notifications clearly identifying the receiving account.

### Native macOS Integration
- **Apple Liquid Glass icons**: 6 selectable app icon styles (`Glass`, `Midnight`, `Azure`, `Clear`, `Obsidian`, `Aurora`) with live Dock switching plus an `Brisk.icon` Icon Composer bundle.
- **Native notifications**: `UNUserNotificationCenter` banners with circular sender/group avatars when unlocked, Brisk logo masking when locked, click-to-open room routing, and custom synthesized notification sounds.
- **App Lock**: passcode protection, Touch ID unlock, idle auto-lock, and notification masking while locked.
- **Floating mini call window**: frameless, resizable `NSPanel` across all Spaces and full-screen apps, backed by zero-copy `AVSampleBufferDisplayLayer` GPU video rendering with a mirrored local PiP tile.

### Calls & Media
- **1:1 voice & video calls** over WebRTC using homeserver-provided TURN credentials (`m.call.*` signaling).
- **Hardware-accelerated quality**: native `1280×720 @ 30fps` macOS capture constraints with H.264 codec preference and `MAINTAIN_RESOLUTION` degradation policy.
- **Device & layout controls**: camera/mic/output selection, desktop & Android screen sharing (`MediaProjection` foreground service), dual-track camera+screen support for Brisk peers (with legacy single-track fallback), Google Meet-style grids and presenter filmstrips, inline call history cards & Recent Calls tab, live reactions, and synthesized acoustic ringtones.

### Conduit Admin Console
- Graphical dashboard for Conduit admin rooms with overview KPI cards, server memory charts, user/room/federation inspection, separate **Bot Thread** and **Admins Chat** views, quick actions, and destructive-command warnings.

### Security & Privacy
- Powered by the audited Rust `matrix-sdk` with end-to-end encryption (SQLite store encrypted with Keychain/Keystore-backed passphrases), server-side key backup, recovery key restore (including space-separated Base58 keys), and encrypted Megolm room-key export/import.
- Session tokens and passphrases are stored in macOS Keychain via `flutter_secure_storage`.
- TURN credentials are fetched dynamically from the homeserver at runtime.
- Zero analytics or third-party tracking.

---

## Architecture

```text
.
├── assets/
│   ├── icons/          # Selectable Liquid Glass app icons
│   ├── logo/           # Brisk SVG & PNG brand marks
│   ├── preview/        # README banner and screenshots
│   └── sounds/         # Original synthesized notification & call WAV audio
├── lib/
│   ├── core/           # Theme, wallpapers, localization, bidi, admin parser
│   ├── platform/       # Keychain, notifications, sounds, mini window, file save
│   ├── services/       # Matrix bridge, WebRTC calls, presence, app lock, watcher
│   ├── state/          # AppController state & multi-account lifecycle
│   ├── src/rust/       # flutter_rust_bridge generated Dart bindings
│   └── ui/             # Desktop shell, timeline, admin console, settings, modals
├── android/            # Android native shell, MediaProjection FGS, BiometricPrompt
├── macos/              # Runner window, AVSampleBuffer mini panel, Brisk.icon
├── windows/            # Win32 dark-mode runner, tray notifications, sound & icon
├── rust/               # Rust Matrix SDK core crate (matrix-sdk + tokio)
├── .github/workflows/  # CI (analyze/test) and Release (macOS, Windows, Android)
└── test/               # Unit and widget tests
```

---

## Getting Started (macOS)

### Prerequisites
- macOS 12.0 or later (Xcode with Command Line Tools)
- Flutter SDK (`>= 3.14` Dart SDK)
- Rust toolchain (`rustup`, `cargo`)
- A Matrix homeserver (e.g., Conduit, Synapse, or Tuwunel) with optional `coturn` TURN server for calls

### 1. Build the Rust Core

```bash
cd rust
cargo build --release
```

Make sure the compiled `libbrisk_matrix_core.dylib` is copied into the macOS app bundle's `Contents/Frameworks/` directory and signed with your development identity (or configure a Run Script build phase in Xcode).

### 2. Fetch Dependencies & Run Tests

```bash
flutter pub get
flutter test
```

### 3. Run or Build the macOS App

```bash
flutter run -d macos
# or for a release bundle:
flutter build macos --release
```

---

## Releases & Installers

Automated GitHub Actions workflows build versioned installers for **macOS (arm64 `.dmg`)**, **Windows (x64 Setup `.exe` & portable `.zip`)**, and **Android (arm64 `.apk`)** on every `v*` tag (and via manual workflow dispatch):

- **macOS (`Brisk-macOS-arm64-vX.Y.Z.dmg`)**: drag **Brisk.app** into `/Applications`.
- **Windows (`Brisk-Windows-x64-Setup-vX.Y.Z.exe` / `Brisk-Windows-x64-vX.Y.Z.zip`)**: run the Inno Setup installer or extract the portable archive on Windows 10/11 (x64).
- **Android (`Brisk-Android-arm64-vX.Y.Z.apk`)**: install directly on Android 12–16 (arm64-v8a).

SHA-256 checksums are published alongside every release artifact.

---

## Platform Status

| Platform | Status |
| --- | --- |
| **macOS** | Supported (primary desktop target, automated `.dmg` releases) |
| **Windows** | Supported (Windows 10/11 x64, automated Setup `.exe` & portable `.zip` releases) |
| **Android** | Supported (Android 12–16 arm64-v8a, automated `.apk` releases) |
| **iOS / Linux** | Planned |

---

## Notes
- **Homeserver URL**: Brisk works with any standard Matrix homeserver. Enter your own server URL (for example `https://matrix.example.com`) on the sign-in screen.
- **Audio Assets**: All bundled notification tones and ringtones are original synthesized PCM audio files documented in [`assets/sounds/CREDITS.txt`](assets/sounds/CREDITS.txt).
- **License**: No explicit open-source license has been added yet. All rights are reserved unless a `LICENSE` file is added by the repository owner.
