#!/usr/bin/env bash
set -euo pipefail

# Builds a styled Retina HiDPI drag-and-drop macOS DMG for Brisk.
# Usage: ./build_dmg.sh <Brisk.app path> <output.dmg path> <background.tiff path> [volume_name] [icon_png_dir]

APP_PATH="${1:?Brisk.app path required}"
OUT_DMG="${2:?Output DMG path required}"
BG_TIFF="${3:?Background TIFF/PNG path required}"
VOL_NAME="${4:-Brisk}"
ICON_DIR="${5:-}"

if [[ ! -d "$APP_PATH" ]]; then
  echo "ERROR: app bundle not found at $APP_PATH" >&2
  exit 1
fi
if [[ ! -f "$BG_TIFF" ]]; then
  echo "ERROR: background image not found at $BG_TIFF" >&2
  exit 1
fi

WORK_DIR="$(mktemp -d)"
MOUNT_POINT="/Volumes/${VOL_NAME}"
RW_DMG="${WORK_DIR}/rw.dmg"
STAGE_DIR="${WORK_DIR}/stage"

cleanup() {
  if [[ -d "$MOUNT_POINT" ]]; then
    hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
  fi
  rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# Detach any stale volume with same name
if [[ -d "$MOUNT_POINT" ]]; then
  hdiutil detach "$MOUNT_POINT" -force >/dev/null 2>&1 || true
fi

mkdir -p "$STAGE_DIR/.background"
cp -R "$APP_PATH" "$STAGE_DIR/Brisk.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp "$BG_TIFF" "$STAGE_DIR/.background/background.tiff"

# Calculate generous RW image size (+80 MB headroom for DS_Store & HFS+ metadata)
APP_MB=$(du -sm "$STAGE_DIR" | awk '{print $1}')
IMG_MB=$((APP_MB + 80))

hdiutil create \
  -srcfolder "$STAGE_DIR" \
  -volname "$VOL_NAME" \
  -fs HFS+ \
  -fsargs "-c c=64,a=16,e=16" \
  -format UDRW \
  -size "${IMG_MB}m" \
  "$RW_DMG" >/dev/null

hdiutil attach -readwrite -noverify -noautoopen "$RW_DMG" -mountpoint "$MOUNT_POINT" >/dev/null

# Optional custom Finder volume icon from Brisk app iconset
if [[ -n "$ICON_DIR" && -d "$ICON_DIR" ]]; then
  ICONSET="${WORK_DIR}/Brisk.iconset"
  mkdir -p "$ICONSET"
  cp "$ICON_DIR/app_icon_16.png" "$ICONSET/icon_16x16.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_32.png" "$ICONSET/icon_16x16@2x.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_32.png" "$ICONSET/icon_32x32.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_64.png" "$ICONSET/icon_32x32@2x.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_128.png" "$ICONSET/icon_128x128.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_256.png" "$ICONSET/icon_128x128@2x.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_256.png" "$ICONSET/icon_256x256.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_512.png" "$ICONSET/icon_256x256@2x.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_512.png" "$ICONSET/icon_512x512.png" 2>/dev/null || true
  cp "$ICON_DIR/app_icon_1024.png" "$ICONSET/icon_512x512@2x.png" 2>/dev/null || true
  if iconutil -c icns "$ICONSET" -o "$MOUNT_POINT/.VolumeIcon.icns" 2>/dev/null; then
    SetFile -a C "$MOUNT_POINT" 2>/dev/null || true
  fi
fi

# Style the Finder window (660 x 440 logical, Retina HiDPI background, zero chrome)
osascript <<EOF
tell application "Finder"
  tell disk "${VOL_NAME}"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set pathbar visible of container window to false
    set sidebar width of container window to 0
    -- Window bounds include ~28px titlebar height -> 440 + 28 = 468
    set the bounds of container window to {260, 180, 920, 648}
    set viewOptions to the icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 108
    set text size of viewOptions to 13
    set label position of viewOptions to bottom
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "Brisk.app" of container window to {186, 188}
    set position of item "Applications" of container window to {474, 188}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF

sync
chmod -Rf go-w "$MOUNT_POINT" 2>/dev/null || true
hdiutil detach "$MOUNT_POINT" >/dev/null

mkdir -p "$(dirname "$OUT_DMG")"
rm -f "$OUT_DMG"
hdiutil convert "$RW_DMG" -format UDZO -imagekey zlib-level=9 -o "$OUT_DMG" >/dev/null
(
  cd "$(dirname "$OUT_DMG")"
  DMG_BASE="$(basename "$OUT_DMG")"
  shasum -a 256 "$DMG_BASE" > "${DMG_BASE}.sha256"
  cat "${DMG_BASE}.sha256"
)
echo "Built styled DMG: $OUT_DMG ($(du -h "$OUT_DMG" | awk '{print $1}'))"
