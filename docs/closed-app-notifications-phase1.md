# Closed-App Notifications — Phase 1 Architecture, Measurements & Phase 2 Push Report

## 1. Android 14/15 Foreground Service Rules (Verified Against `targetSdk = 35`)

Brisk targets Android 15 (`targetSdk = 35`, `compileSdk = 36`).

| Rule | `dataSync` (NOT used) | `remoteMessaging` (USED by `BriskSyncService`) |
| --- | --- | --- |
| Android 15 cumulative background limit | **6 hours per 24-hour window**; OS triggers `onTimeout()` and crashes with `RemoteServiceException` if not stopped immediately | **No 6-hour cap** (designed specifically for persistent messaging connections) |
| Launch from `BOOT_COMPLETED` on Android 15 | **Blocked** (`ForegroundServiceStartNotAllowedException`) | **Allowed** (not on the Android 15 `BOOT_COMPLETED` restricted list) |
| Required manifest permission | `FOREGROUND_SERVICE_DATA_SYNC` | `FOREGROUND_SERVICE_REMOTE_MESSAGING` |

### Defensive Implementation Details (`BriskSyncService.kt`, `BriskBootReceiver.kt`, `BriskBgCredentialsStore.kt`, `BriskNotifDedupe.kt`)
- **Strict opt-in with battery note:** Off by default (`background_notifications_enabled = false`). Settings → Notifications explains that enabling it runs a persistent low-priority silent notification (`IMPORTANCE_MIN`, `VISIBILITY_SECRET`) with modest extra battery usage and no external push servers.
- **Encrypted credentials at rest:** Access tokens are encrypted via hardware-backed **Android Keystore AES-256-GCM** (`brisk_bg_sync_aes_v1`). Disabling the toggle, logging out, or deleting an account wipes the encrypted store immediately.
- **Network changes:** `ConnectivityManager.registerDefaultNetworkCallback(...)` cancels active HTTP polls and pauses threads when offline (zero spin loop), and reconnects immediately when Wi-Fi / cellular returns or switches.
- **Timeout & OEM safety:** Implements `onTimeout(startId, fgsType)` defensively to stop cleanly, and catches `ForegroundServiceStartNotAllowedException` / `SecurityException` on aggressive OEM ROMs.
- **No duplicate polling or notifications:** While `MainActivity` is alive (`isFlutterUiActive = true`), `BriskSyncService` keeps the FGS running to prevent OS process kill without starting a second `/v3/sync` loop. When closed (`onDestroy`) or after reboot (`BOOT_COMPLETED`), `BriskSyncService` runs its filtered `/_matrix/client/v3/sync?timeout=30000` loop and shares the persisted 300-entry `BriskNotifDedupe` ring buffer with `MainActivity`.
- **Mute & lock-screen privacy:** Skips muted rooms, globally muted accounts, `m.replace` edits, and call-ended notices; always attaches `VISIBILITY_PRIVATE` + generic `setPublicVersion("Brisk — New message")` so lock-screen privacy is honored.
- **E2EE limitation when UI process is dead:** Because the lightweight Kotlin service does not open the Rust Olm/Megolm SQLite store (avoiding SQLite lock contention and ~60–90 MB Flutter engine RAM), encrypted events arriving while the UI process is completely closed display `"Encrypted message"` (or `"New message"` when lock-screen privacy is on) until tapped to open Brisk.

## 2. Desktop (macOS & Windows)
- **macOS (`AppDelegate.swift`, `MainFlutterWindow.swift`):**
  - Native `NSStatusItem` in the menu bar with monochrome template `B` icon, live unread count badge, **Open Brisk**, and **Quit Brisk (⌘Q)**.
  - Closing the window hides it to the menu bar (`windowShouldClose` -> `orderOut(nil)`) when "Close to menu bar" is enabled; `⌘Q`, App Menu → Quit, and Menu Bar → Quit Brisk set `isExplicitlyQuitting = true` and terminate cleanly. Clicking the Dock icon reopens the hidden window (`applicationShouldHandleReopen`).
  - Optional **Launch at login** via macOS 13+ `SMAppService.mainApp` (honestly surfaces `requiresApproval` if macOS asks the user to approve in System Settings → Login Items).
- **Windows (`flutter_window.h`, `flutter_window.cpp`):**
  - Native `Shell_NotifyIconW` system tray icon with unread tooltip, left-click/double-click restore, right-click popup menu (**Open Brisk** / **Quit Brisk**), and `WM_CLOSE` hide-to-tray when enabled (`!is_quitting_`).
  - Optional **Launch at login** via `HKCU\Software\Microsoft\Windows\CurrentVersion\Run` (`"Brisk"`).

## 3. Data & Battery Measurements

### Measured (Controlled Local `/v3/sync` Benchmark)
Executed by `test/background_notifications_service_test.dart` against a loopback HTTP Matrix `/v3/sync` mock using `BriskSyncService`'s exact minimal filter (`timeout=30000`, `since` token, `Authorization` header, empty delta response):
- **Measured wire overhead per idle 30s long-poll cycle:** `866.0 B` (request line + minimal filter + headers + empty JSON delta response; TLS record framing adds ~150–300 B on keep-alive TCP, ~1.5 KB on cold reconnect).
- **Projected idle mobile data (120 cycles/hour):** `101.5 KB/hour` (`2.38 MB/day` on a stable connection, excluding TLS framing and media).
- **Live on-device telemetry:** `BriskSyncService.getStats()` reports real `syncCycles`, `bytesReceived`, `bytesSent`, `notificationsPosted`, `networkTransitions`, and `uptimeSeconds` directly in Settings → Notifications.

### Unverified on Real Hardware
- **Real Android 14/15 battery drain (`dumpsys batterystats` over 8–24h on cellular/Wi-Fi + Doze), actual device reboot (`BOOT_COMPLETED`), and OEM Doze killer behavior:** Not measured yet (no physical Android test phone connected during this batch).
- **Windows runtime tray & `HKCU\Run`:** Compiled/reviewed in C++ only; not executed on real Windows yet.

## 4. Phase 2 Report Only — What UnifiedPush / FCM Would Need Later

*No external push services were implemented in Phase 1. Below is what Phase 2 will require when we add true push notifications:*

### A. UnifiedPush (Privacy-First, No Google Dependency)
1. **Android client connector:** Add `org.unifiedpush.android:connector` (`Apache-2.0`) or `unifiedpush` Flutter plugin (`Apache-2.0`), declare the UnifiedPush receiver intents, and let the user pick an installed distributor (e.g., `ntfy`, `Sunup`, `NextPush`).
2. **Matrix Pusher registration:** Call `POST /_matrix/client/v3/pushers/set` with `kind: "http"`, `app_id`, `pushkey` (the UnifiedPush endpoint URL), and `data.url` pointing to a Matrix Push Gateway (either built into the distributor such as `ntfy`'s Matrix gateway `/_matrix/push/v1/notify`, or self-hosted **Sygnal**).
3. **Homeserver requirements:** The homeserver (Conduit 0.10.12 / Tuwunel 2.1.1 / Synapse) must have outbound HTTPS access to the push gateway URL and support `/_matrix/client/v3/pushers/set` (Conduit 0.10.12 and Tuwunel 2.1.1 both support HTTP pushers, though federation/outbound firewall rules on the server must permit reaching the gateway).
4. **E2EE wake-to-decrypt:** Matrix push gateways receive only `event_id` + `room_id` + unread count (never plaintext for encrypted rooms). On push wakeup, Android wakes a short-lived worker/Rust call to fetch & decrypt the event locally before posting the notification.

### B. Firebase Cloud Messaging (FCM — Best Battery & iOS/Android Reachability)
1. **Google / Firebase project & credentials:** Requires a Firebase project (`google-services.json` on Android, APNs key for iOS/macOS), plus running a self-hosted **Sygnal** push gateway holding the FCM service-account key (`https://push.yourdomain/_matrix/push/v1/notify`).
2. **Privacy & regional tradeoffs:** Notification wakeups traverse Google's FCM servers (metadata: device token + timestamp; payload stays opaque `event_id` + `room_id` only). Devices without Google Play Services (or behind networks blocking Google endpoints) cannot receive FCM and must fall back to UnifiedPush or Phase 1's `remoteMessaging` background service.
3. **Build & Play Store implications:** Adds `com.google.firebase:firebase-messaging` (proprietary Google Play Services SDK — should be isolated behind a separate build flavor or optional dependency so FOSS / de-Googled builds remain clean).
