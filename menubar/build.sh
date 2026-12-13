#!/bin/bash
# 메뉴바 앱 ClaudeInbox 를 빌드해 ~/Applications 에 설치하고, 로그인할 때 자동으로 뜨게 등록한다.
#   build.sh              빌드 + 설치 + 실행
#   build.sh --uninstall  내리고 지운다
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
app="$HOME/Applications/ClaudeInbox.app"
label="local.claude-inbox"
plist="$HOME/Library/LaunchAgents/$label.plist"

launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
if [ "${1:-}" = "--uninstall" ]; then
  rm -rf "$app" "$plist"
  echo "지움: $app, $plist"
  exit 0
fi

mkdir -p "$app/Contents/MacOS" "$HOME/Library/LaunchAgents"
swiftc -O -swift-version 5 "$here/ClaudeInbox.swift" -o "$app/Contents/MacOS/ClaudeInbox"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$label</string>
  <key>CFBundleName</key><string>ClaudeInbox</string>
  <key>CFBundleExecutable</key><string>ClaudeInbox</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>LSUIElement</key><true/>
  <key>NSAppleEventsUsageDescription</key><string>항목을 눌렀을 때 해당 iTerm 탭으로 이동합니다.</string>
</dict></plist>
EOF
codesign --force -s - "$app" >/dev/null 2>&1

cat > "$plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$app/Contents/MacOS/ClaudeInbox</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
</dict></plist>
EOF
launchctl bootstrap "gui/$(id -u)" "$plist"
echo "설치·실행: $app"
