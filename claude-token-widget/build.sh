#!/bin/bash
# Build và cài vào ~/Applications. Cần macOS 13+ và Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  echo "Thiếu Command Line Tools. Chạy: xcode-select --install" >&2
  exit 1
fi

APP="build/Claude Token.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos13.0" \
  Sources/*.swift -o "$APP/Contents/MacOS/ClaudeToken"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>local.claude-token-widget</string>
  <key>CFBundleName</key><string>Claude Token</string>
  <key>CFBundleExecutable</key><string>ClaudeToken</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"

# Chờ bản cũ thoát hẳn, nếu không `open` báo lỗi -600.
pkill -x ClaudeToken || true
for _ in {1..20}; do pgrep -x ClaudeToken >/dev/null || break; sleep 0.25; done
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Claude Token.app"
cp -R "$APP" "$HOME/Applications/"
for i in {1..5}; do
  sleep 1
  if open "$HOME/Applications/Claude Token.app"; then break; fi
  if [ "$i" = 5 ]; then echo "Đã cài nhưng chưa mở được, hãy mở tay trong ~/Applications" >&2; exit 1; fi
done
echo "Đã cài: ~/Applications/Claude Token.app"
