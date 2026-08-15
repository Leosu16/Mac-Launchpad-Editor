#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
BUILD_DIR="$PROJECT_DIR/.build/macos-app"
DOWNLOAD_DIR="$PROJECT_DIR/.build/downloads"
DIST_DIR="$PROJECT_DIR/dist"
APP_PATH="$DIST_DIR/Mac Launchpad Editor.app"
CONTENTS="$APP_PATH/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"
BACKEND_DIR="$RESOURCES_DIR/backend"
PYTHON_RELEASE="20260728"
PYTHON_VERSION="3.10.20"

ARM_ARCHIVE="cpython-${PYTHON_VERSION}+${PYTHON_RELEASE}-aarch64-apple-darwin-install_only.tar.gz"
INTEL_ARCHIVE="cpython-${PYTHON_VERSION}+${PYTHON_RELEASE}-x86_64-apple-darwin-install_only.tar.gz"
ARM_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PYTHON_RELEASE}/cpython-${PYTHON_VERSION}%2B${PYTHON_RELEASE}-aarch64-apple-darwin-install_only.tar.gz"
INTEL_URL="https://github.com/astral-sh/python-build-standalone/releases/download/${PYTHON_RELEASE}/cpython-${PYTHON_VERSION}%2B${PYTHON_RELEASE}-x86_64-apple-darwin-install_only.tar.gz"
ARM_SHA256="9d4c299e49b7b08f13b595e190a226b417802e1d199ed53040cddee90aecc4b0"
INTEL_SHA256="2d74546aff6bd780bd9042dc46319dcd83dd9b889f636503f16fcb2d63b97957"

mkdir -p "$BUILD_DIR" "$DOWNLOAD_DIR" "$DIST_DIR"
rm -rf "$APP_PATH" "$BUILD_DIR/stage" "$BUILD_DIR/AppIcon.iconset"
mkdir -p "$MACOS_DIR" "$BACKEND_DIR" "$BUILD_DIR/stage"

download_runtime() {
  local url="$1"
  local expected="$2"
  local destination="$3"
  if [[ -f "$destination" ]] && [[ "$(/usr/bin/shasum -a 256 "$destination" | /usr/bin/awk '{print $1}')" == "$expected" ]]; then
    return
  fi
  rm -f "$destination"
  /usr/bin/curl -L --fail --show-error --progress-bar "$url" -o "$destination"
  local actual="$(/usr/bin/shasum -a 256 "$destination" | /usr/bin/awk '{print $1}')"
  if [[ "$actual" != "$expected" ]]; then
    echo "Checksum mismatch for $destination" >&2
    exit 1
  fi
}

install_runtime() {
  local archive="$1"
  local destination="$2"
  local stage="$BUILD_DIR/stage/${destination:t}"
  rm -rf "$stage" "$destination"
  mkdir -p "$stage" "$destination"
  /usr/bin/tar -xzf "$archive" -C "$stage"
  /usr/bin/ditto "$stage/python" "$destination"
}

compile_slice() {
  local source="$1"
  local architecture="$2"
  local output="$3"
  shift 3
  /usr/bin/swiftc -O -module-cache-path "$BUILD_DIR/swift-cache-$architecture" \
    -target "$architecture-apple-macosx13.0" "$source" "$@" -o "$output"
}

compile_universal() {
  local source="$1"
  local output="$2"
  shift 2
  local arm_output="$BUILD_DIR/${output:t}-arm64"
  local intel_output="$BUILD_DIR/${output:t}-x86_64"
  compile_slice "$source" arm64 "$arm_output" "$@"
  compile_slice "$source" x86_64 "$intel_output" "$@"
  /usr/bin/lipo -create "$arm_output" "$intel_output" -output "$output"
  /bin/chmod 755 "$output"
}

compile_app_slice() {
  local architecture="$1"
  local output="$2"
  /usr/bin/swiftc -O -swift-version 5 -module-cache-path "$BUILD_DIR/swift-cache-app-$architecture" \
    -target "$architecture-apple-macosx26.0" \
    "$PROJECT_DIR/macos/AppMain.swift" \
    "$PROJECT_DIR/macos/Models.swift" \
    "$PROJECT_DIR/macos/Backend.swift" \
    "$PROJECT_DIR/macos/EditorStore.swift" \
    "$PROJECT_DIR/macos/NativeLaunchpadGrid.swift" \
    "$PROJECT_DIR/macos/Views.swift" \
    -framework AppKit -framework SwiftUI -o "$output"
}

compile_app_universal() {
  local output="$1"
  local arm_output="$BUILD_DIR/MacLaunchpadEditor-arm64"
  local intel_output="$BUILD_DIR/MacLaunchpadEditor-x86_64"
  compile_app_slice arm64 "$arm_output"
  compile_app_slice x86_64 "$intel_output"
  /usr/bin/lipo -create "$arm_output" "$intel_output" -output "$output"
  /bin/chmod 755 "$output"
}

download_runtime "$ARM_URL" "$ARM_SHA256" "$DOWNLOAD_DIR/$ARM_ARCHIVE"
download_runtime "$INTEL_URL" "$INTEL_SHA256" "$DOWNLOAD_DIR/$INTEL_ARCHIVE"
install_runtime "$DOWNLOAD_DIR/$ARM_ARCHIVE" "$RESOURCES_DIR/python-arm64"
install_runtime "$DOWNLOAD_DIR/$INTEL_ARCHIVE" "$RESOURCES_DIR/python-x86_64"

compile_app_universal "$MACOS_DIR/Mac Launchpad Editor"
compile_universal "$PROJECT_DIR/bookmark-helper.swift" "$BACKEND_DIR/bookmark-helper" -framework Foundation
compile_universal "$PROJECT_DIR/icon-helper.swift" "$BACKEND_DIR/icon-helper" -framework AppKit

/bin/cp "$PROJECT_DIR/macos/Info.plist" "$CONTENTS/Info.plist"
/bin/cp "$PROJECT_DIR/server.py" "$BACKEND_DIR/"
/bin/cp "$PROJECT_DIR/LICENSE" "$PROJECT_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES_DIR/"

/usr/bin/swiftc -O -module-cache-path "$BUILD_DIR/swift-cache-icon" \
  -target arm64-apple-macosx13.0 "$PROJECT_DIR/macos/GenerateIcon.swift" -framework AppKit \
  -o "$BUILD_DIR/generate-icon"
"$BUILD_DIR/generate-icon" "$BUILD_DIR/AppIcon-1024.png"
mkdir -p "$BUILD_DIR/AppIcon.iconset"
for size in 16 32 128 256 512; do
  /usr/bin/sips -z "$size" "$size" "$BUILD_DIR/AppIcon-1024.png" --out "$BUILD_DIR/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  /usr/bin/sips -z "$double" "$double" "$BUILD_DIR/AppIcon-1024.png" --out "$BUILD_DIR/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
/usr/bin/swiftc -O -module-cache-path "$BUILD_DIR/swift-cache-icon" \
  -target arm64-apple-macosx13.0 "$PROJECT_DIR/macos/PackIcon.swift" \
  -o "$BUILD_DIR/pack-icon"
"$BUILD_DIR/pack-icon" "$BUILD_DIR/AppIcon.iconset" "$RESOURCES_DIR/AppIcon.icns"

/usr/bin/codesign --force --deep --sign - --timestamp=none "$APP_PATH"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_PATH"

ZIP_PATH="$DIST_DIR/Mac-Launchpad-Editor-macOS-universal.zip"
rm -f "$ZIP_PATH"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$ZIP_PATH"

DMG_ROOT="$BUILD_DIR/dmg-root"
DMG_PATH="$DIST_DIR/Mac-Launchpad-Editor-macOS-universal.dmg"
if [[ "${SKIP_DMG:-0}" != "1" ]]; then
  rm -rf "$DMG_ROOT"
  rm -f "$DMG_PATH"
  mkdir -p "$DMG_ROOT"
  /usr/bin/ditto "$APP_PATH" "$DMG_ROOT/Mac Launchpad Editor.app"
  /bin/ln -s /Applications "$DMG_ROOT/Applications"
  /usr/bin/hdiutil create -volname "Mac Launchpad Editor" -srcfolder "$DMG_ROOT" \
    -ov -format UDZO "$DMG_PATH" >/dev/null
fi

echo "Built: $APP_PATH"
echo "Release: $ZIP_PATH"
if [[ "${SKIP_DMG:-0}" != "1" ]]; then echo "Installer: $DMG_PATH"; fi
