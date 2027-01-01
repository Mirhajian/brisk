# Brisk Third-Party Licenses & SPDX Inventory

> **Project License:** Brisk (`brisk_matrix_core` — `app/rust/Cargo.toml:5`) is licensed under **`Apache-2.0`**.  
> **Scope:** Direct Rust dependencies (`app/rust/Cargo.toml`), planned `matrix-sdk-ui` evaluation dependencies (`0.21.0`), notable transitive `MPL-2.0` crates, and direct Flutter/Dart dependencies (`app/pubspec.yaml`).  
> **Verification Status:** Rust crates marked *local cache* were verified directly from `Cargo.toml` under `~/.cargo/registry/src/`. Dart packages and `matrix-sdk-ui 0.21.0` (not yet fetched locally) were verified via `pub.dev` / `docs.rs` / crates.io.

---

## 1. Rust Dependencies (`app/rust/Cargo.toml`)

| Crate | Version (Locked / Target) | SPDX License | Source |
| --- | --- | --- | --- |
| `matrix-sdk` | `0.21.0` | `Apache-2.0` | local cache |
| `matrix-sdk-base` | `0.21.0` | `Apache-2.0` | local cache (transitive) |
| `matrix-sdk-common` | `0.21.0` | `Apache-2.0` | local cache (transitive) |
| `matrix-sdk-crypto` | `0.21.0` | `Apache-2.0` | local cache (transitive) |
| `matrix-sdk-sqlite` | `0.21.0` | `Apache-2.0` | local cache (transitive) |
| `matrix-sdk-store-encryption` | `0.21.0` | `Apache-2.0` | local cache (transitive) |
| `flutter_rust_bridge` | `2.13.0` | `MIT` | local cache |
| `reqwest` | `0.13.5` | `MIT OR Apache-2.0` | local cache |
| `tokio` | `1.55.0` (req `1.54.1`) | `MIT` | local cache |
| `anyhow` | `1.0.98` | `MIT OR Apache-2.0` | local cache |
| `serde` | `1.0.230` | `MIT OR Apache-2.0` | local cache |
| `serde_json` | `1.0.157` | `MIT OR Apache-2.0` | local cache |
| `once_cell` | `1.21.4` | `MIT OR Apache-2.0` | local cache |
| `mime` | `0.3.18` | `MIT OR Apache-2.0` | local cache |
| `rusqlite` *(+ bundled SQLite 3 with FTS5)* | `0.43.0` | `MIT` *(wrapper)* / `Public Domain` *(SQLite)* | local cache (already transitive via `matrix-sdk-sqlite`) |
| `rustls` *(Android target)* | `0.23.49` | `Apache-2.0 OR ISC OR MIT` | local cache |
| `webpki-roots` *(Android target)* | `1.0.12` | `CDLA-Permissive-2.0` | local cache |

### Already-Present Transitive Weak-Copyleft Crates (`MPL-2.0`)

| Crate | Version (Locked) | SPDX License | Notes |
| --- | --- | --- | --- |
| `eyeball` | `0.8.8` | `MPL-2.0` | File-level weak copyleft; unmodified dependency, compatible with `Apache-2.0` app distribution |
| `eyeball-im` | `0.9.1` | `MPL-2.0` | File-level weak copyleft; unmodified dependency, compatible with `Apache-2.0` app distribution |

### Planned Dependency (Not Yet Added to `Cargo.toml` — Spike in Phase 2A.1.5)

| Crate | Planned Version | SPDX License | Source |
| --- | --- | --- | --- |
| `matrix-sdk-ui` | `0.21.0` | `Apache-2.0` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `eyeball-im-util` *(transitive)* | `0.11` | `MPL-2.0` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `jiff` *(transitive)* | `1.1` | `MIT OR Unlicense` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `emojis` *(transitive)* | `0.9.1` | `MIT OR Apache-2.0` *(+ `Unicode-3.0` data)* | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `async-rx` *(transitive)* | `0.2.1` | `MIT OR Apache-2.0` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `unicode-segmentation` *(transitive)* | *(latest compat)* | `MIT OR Apache-2.0` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `async_cell` *(transitive)* | *(latest compat)* | `MIT` | verified via `docs.rs` / crates.io (not yet fetched locally) |
| `fuzzy-matcher` *(transitive)* | *(latest compat)* | `MIT` | verified via `docs.rs` / crates.io (not yet fetched locally) |

---

## 2. Flutter / Dart Direct Dependencies (`app/pubspec.yaml`)

| Package | Version (Locked) | SPDX License | Source |
| --- | --- | --- | --- |
| `flutter` (SDK) | SDK (`^3.14.0`) | `BSD-3-Clause` | Flutter SDK |
| `material_ui` | `1.14.0` (`^1.1.0`) | `BSD-3-Clause` | `pub.dev` |
| `cupertino_icons` | `1.0.9` (`^1.0.8`) | `MIT` | `pub.dev` |
| `flutter_secure_storage` | `11.2.0` | `BSD-3-Clause` | `pub.dev` |
| `path_provider` | `2.1.7` | `BSD-3-Clause` | `pub.dev` |
| `flutter_rust_bridge` | `2.13.0` | `MIT` | local Cargo cache (dual crate/package) |
| `intl` | `0.20.3` | `BSD-3-Clause` | `pub.dev` |
| `lucide_icons_flutter` *(+ upstream Lucide Icons)* | `4.0.5` | `MIT` *(wrapper)* / `ISC` *(Lucide icon glyphs)* | `pub.dev` / `lucide.dev` |
| `file_selector` | `1.1.0` | `BSD-3-Clause` | `pub.dev` |
| `shared_preferences` | `2.5.6` | `BSD-3-Clause` | `pub.dev` |
| `flutter_webrtc` | `1.8.0` | `MIT` | `pub.dev` |
| `crypto` | `3.0.8` (`^3.0.8`) | `BSD-3-Clause` | `pub.dev` (Google Dart package) |
| `url_launcher` | `6.3.3` | `BSD-3-Clause` | `pub.dev` (Flutter team) |
| `record` *(+ `record_android`, `record_darwin`, `record_windows`)* | `7.2.0` | `BSD-3-Clause` | `pub.dev` (OS-native audio capture; zero GPL) |
| `audioplayers` *(+ `audioplayers_android`, `audioplayers_darwin`, `audioplayers_windows`)* | `6.8.1` | `MIT` | `pub.dev` (Blue Fire; OS-native playback) |
| `video_player` *(+ `video_player_android`, `video_player_avfoundation`)* | `2.14.1` | `BSD-3-Clause` | `pub.dev` (Flutter team; Android Media3 `Apache-2.0` / macOS AVFoundation) |
| `video_player_win` | `3.3.2` | `BSD-3-Clause` | `pub.dev` (Windows Media Foundation native plugin; zero FFmpeg/GPL) |
| `open_filex` | `5.0.0` | `BSD-3-Clause` | `pub.dev` (native OS document/file viewer bridge) |
| `image_picker` | `1.2.4` | `Apache-2.0` | `pub.dev` (Flutter team; Android camera/gallery, desktop delegates to `file_selector`) |
| `blurhash_dart` *(+ `image` `4.15.1`)* | `1.2.1` | `MIT` | `pub.dev` (pure Dart) |
| `markdown` | `7.4.0` | `BSD-3-Clause` | `pub.dev` (Dart team; pure Dart) |
| `html` | `0.15.8` | `MIT` | `pub.dev` (Dart team; pure Dart) |
| `flutter_map` | `8.4.0` | `BSD-3-Clause` | `pub.dev` (pure Flutter/Dart OSM map widget; zero native GPL) |
| `latlong2` | `0.10.1` | `Apache-2.0` | `pub.dev` (pure Dart coordinates math) |
| `qr` | `4.0.1` | `BSD-3-Clause` | local `.pub-cache` (pure Dart QR encoder; zero native GPL) |
| `zxing2` | `0.2.4` | `BSD-3-Clause` | local `.pub-cache` (pure Dart QR image decoder for Windows/macOS/Android) |
| `mobile_scanner` | `7.5.1` | `BSD-3-Clause` | local `.pub-cache` (Android CameraX/bundled ML Kit, macOS/iOS AVFoundation/Vision) |
| `flutter_lints` *(dev)* | `6.0.0` | `BSD-3-Clause` | `pub.dev` |
| `flutter_test` *(dev)* | SDK | `BSD-3-Clause` | Flutter SDK |

---

## 3. Bundled Fonts & Visual Assets (`app/assets/`)

| Asset | Version / Commit | SPDX License | Source |
| --- | --- | --- | --- |
| `Vazirmatn` (`Regular` 400, `Medium` 500, `SemiBold` 600, `Bold` 700) | `v33.003` | `OFL-1.1` | official release `rastikerdar/vazirmatn` (`OFL-Vazirmatn.txt` included alongside font files) |
| Microsoft Fluent Emoji (`3D` rendered to `64×64` WebP + `BriskFluentEmoji.ttf` CBDT/CBLC font + `manifest.json`, non-Apple platforms) | `1ffb34c752ecf5d402f04cfb4b392c77f57c54bc` | `MIT` | [microsoft/fluentui-emoji](https://github.com/microsoft/fluentui-emoji) (`app/assets/emoji/LICENSE-fluentui-emoji.txt` included alongside WebP assets) |
| Unicode Emoji Ordering Data (`emoji-test.txt`, CLDR keyboard order) | `16.0` | `Unicode-3.0` | [unicode.org/Public/emoji/16.0/emoji-test.txt](https://unicode.org/Public/emoji/16.0/emoji-test.txt) |

---

## 4. Compliance Notes

- **No GPL/AGPL dependencies** are introduced by Brisk or the planned `matrix-sdk-ui 0.21.0` integration.
- **`OFL-1.1` (`Vazirmatn`):** SIL Open Font License Version 1.1 (Copyright 2015 The Vazirmatn Project Authors). Permitted to bundle, embed, and redistribute with the application as long as the font software is not sold by itself and `OFL-Vazirmatn.txt` is retained.
- **`MPL-2.0` (`eyeball`, `eyeball-im`, planned `eyeball-im-util`):** File-level weak copyleft. Using them unmodified from crates.io imposes no copyleft obligations on Brisk's own code; if any source file of an `MPL-2.0` crate is ever modified, those modifications must remain under `MPL-2.0` and be disclosed.
- **`CDLA-Permissive-2.0` (`webpki-roots`):** Permissive data license used only on Android while the `webpki-roots` workaround remains active (see `BUG-049`).
- Re-verify all newly resolved transitive licenses via `cargo license` / `flutter pub` when `matrix-sdk-ui 0.21.0` is added in Phase 2A.1.5 / 2A.5.
