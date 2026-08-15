#!/bin/zsh
set -euo pipefail

PROJECT_DIR="${0:A:h:h}"
AUDIT_DIR="$(/usr/bin/mktemp -d /private/tmp/mac-launchpad-editor-audit.XXXXXX)"
trap '/bin/rm -rf "$AUDIT_DIR"' EXIT

cd "$PROJECT_DIR"

echo "Checking Python source and database round-trip…"
PYTHONDONTWRITEBYTECODE=1 /usr/bin/python3 -c \
  'compile(open("server.py", "rb").read(), "server.py", "exec")'
MAC_LAUNCHPAD_EDITOR_TOKEN=audit-token \
  PYTHONDONTWRITEBYTECODE=1 \
  MAC_LAUNCHPAD_DATA_DIR="$AUDIT_DIR/data" \
  MAC_LAUNCHPAD_CACHE_DIR="$AUDIT_DIR/cache" \
  /usr/bin/python3 server.py --self-test

echo "Checking native Swift sources for both architectures…"
for architecture in arm64 x86_64; do
  /usr/bin/swiftc -typecheck -warnings-as-errors -swift-version 5 \
    -module-cache-path "$AUDIT_DIR/swift-cache-$architecture" \
    -target "$architecture-apple-macosx26.0" \
    macos/AppMain.swift macos/Models.swift macos/Backend.swift \
    macos/EditorStore.swift macos/NativeLaunchpadGrid.swift macos/Views.swift \
    -framework AppKit -framework SwiftUI
done

echo "Checking folder drag state transitions…"
/usr/bin/swiftc -parse-as-library -swift-version 5 \
  -module-cache-path "$AUDIT_DIR/swift-cache-folder-test" \
  macos/Models.swift macos/Backend.swift macos/EditorStore.swift \
  tests/FolderDragStateTest.swift \
  -framework AppKit -framework SwiftUI \
  -o "$AUDIT_DIR/folder-drag-state-test"
"$AUDIT_DIR/folder-drag-state-test"

echo "Checking native paging and fixed canvas…"
/usr/bin/swiftc -parse-as-library -swift-version 5 \
  -module-cache-path "$AUDIT_DIR/swift-cache-native-test" \
  macos/Models.swift macos/Backend.swift macos/EditorStore.swift \
  macos/NativeLaunchpadGrid.swift tests/NativeInteractionTest.swift \
  -framework AppKit -framework SwiftUI \
  -o "$AUDIT_DIR/native-interaction-test"
"$AUDIT_DIR/native-interaction-test"

echo "Checking application metadata…"
/usr/bin/plutil -lint macos/Info.plist

APP_PATH="$PROJECT_DIR/dist/Mac Launchpad Editor.app"
if [[ -d "$APP_PATH" ]]; then
  echo "Checking packaged application…"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_PATH"
  architectures="$(/usr/bin/lipo -archs "$APP_PATH/Contents/MacOS/Mac Launchpad Editor")"
  [[ "$architectures" == *arm64* && "$architectures" == *x86_64* ]]
  if /usr/bin/otool -L "$APP_PATH/Contents/MacOS/Mac Launchpad Editor" | /usr/bin/grep -q WebKit; then
    echo "Unexpected WebKit dependency" >&2
    exit 1
  fi
fi

for archive in dist/*.zip(N); do
  /usr/bin/unzip -tq "$archive"
done

for image in dist/*.dmg(N); do
  /usr/bin/hdiutil verify "$image" >/dev/null
done

echo "Audit passed."
