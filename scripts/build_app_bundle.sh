#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_CONFIG="${BUILD_CONFIG:-release}"
APP_DISPLAY_NAME="${APP_DISPLAY_NAME:-RecallGuard}"
APP_EXECUTABLE_NAME="${APP_EXECUTABLE_NAME:-RecallGuardApp}"
BUNDLE_ID="${BUNDLE_ID:-com.pigpeppa.recallguard.dev}"
BUNDLE_VERSION="${BUNDLE_VERSION:-1}"
SHORT_VERSION="${SHORT_VERSION:-0.1.0}"
OUTPUT_DIR="${OUTPUT_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE_PATH="$OUTPUT_DIR/${APP_DISPLAY_NAME}.app"
ICON_SOURCE_PATH="${ICON_SOURCE_PATH:-$ROOT_DIR/material-symbols_bookmark-stacks-outline.png}"
ICON_BASENAME="${ICON_BASENAME:-AppIcon}"

create_icns_from_png() {
  local source_png="$1"
  local output_icns="$2"

  if [[ ! -f "$source_png" ]]; then
    echo "Icon source not found at: $source_png"
    return 1
  fi
  if ! command -v sips >/dev/null 2>&1; then
    echo "sips is not available; skipping icon generation"
    return 1
  fi
  if ! command -v iconutil >/dev/null 2>&1; then
    echo "iconutil is not available; skipping icon generation"
    return 1
  fi

  local temp_dir iconset_dir
  temp_dir="$(mktemp -d)"
  iconset_dir="$temp_dir/${ICON_BASENAME}.iconset"
  mkdir -p "$iconset_dir"

  local sizes=("16" "32" "128" "256" "512")
  for size in "${sizes[@]}"; do
    sips -z "$size" "$size" "$source_png" --out "$iconset_dir/icon_${size}x${size}.png" >/dev/null
    local size2x=$((size * 2))
    sips -z "$size2x" "$size2x" "$source_png" --out "$iconset_dir/icon_${size}x${size}@2x.png" >/dev/null
  done
  cp "$source_png" "$iconset_dir/icon_512x512@2x.png"

  iconutil -c icns "$iconset_dir" -o "$output_icns"
  rm -rf "$temp_dir"
}

echo "Building product '$APP_EXECUTABLE_NAME' ($BUILD_CONFIG)..."
swift build -c "$BUILD_CONFIG" --product "$APP_EXECUTABLE_NAME" --package-path "$ROOT_DIR"

BIN_DIR="$(swift build -c "$BUILD_CONFIG" --product "$APP_EXECUTABLE_NAME" --package-path "$ROOT_DIR" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_EXECUTABLE_NAME"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "ERROR: Built binary not found: $BIN_PATH" >&2
  exit 1
fi

echo "Creating app bundle at: $APP_BUNDLE_PATH"
rm -rf "$APP_BUNDLE_PATH"
mkdir -p "$APP_BUNDLE_PATH/Contents/MacOS" "$APP_BUNDLE_PATH/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE_PATH/Contents/MacOS/$APP_EXECUTABLE_NAME"

ICON_FILE_NAME=""
if create_icns_from_png "$ICON_SOURCE_PATH" "$APP_BUNDLE_PATH/Contents/Resources/${ICON_BASENAME}.icns"; then
  ICON_FILE_NAME="${ICON_BASENAME}.icns"
  echo "Bundled app icon: $ICON_FILE_NAME"
else
  echo "Proceeding without bundled app icon"
fi

ICON_PLIST_SECTION=""
if [[ -n "$ICON_FILE_NAME" ]]; then
  ICON_PLIST_SECTION="  <key>CFBundleIconFile</key>
  <string>${ICON_FILE_NAME}</string>"
fi

if [[ -f "$ROOT_DIR/scripts/paddle_ocr_bridge.py" ]]; then
  cp "$ROOT_DIR/scripts/paddle_ocr_bridge.py" "$APP_BUNDLE_PATH/Contents/Resources/paddle_ocr_bridge.py"
  chmod +x "$APP_BUNDLE_PATH/Contents/Resources/paddle_ocr_bridge.py"
fi

cat > "$APP_BUNDLE_PATH/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_DISPLAY_NAME}</string>
  <key>CFBundleExecutable</key>
  <string>${APP_EXECUTABLE_NAME}</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_DISPLAY_NAME}</string>
${ICON_PLIST_SECTION}
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${SHORT_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUNDLE_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>RecallGuard uses screen capture to build your private on-device recall timeline.</string>
</dict>
</plist>
PLIST

if command -v xattr >/dev/null 2>&1; then
  xattr -cr "$APP_BUNDLE_PATH" || true
fi

echo "Ad-hoc signing app bundle..."
codesign --force --deep --sign - "$APP_BUNDLE_PATH"

echo
echo "Done. App bundle created:"
echo "  $APP_BUNDLE_PATH"
echo
echo "Next:"
echo "  1) Move the app to /Applications (recommended)"
echo "  2) Launch it once"
echo "  3) In macOS Settings > Privacy & Security > Screen Recording, enable '${APP_DISPLAY_NAME}'"
