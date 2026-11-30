#!/bin/bash
# Builds Snow into ~/Library/Application Support/Snow and starts it at login.
set -euo pipefail
DEST="$HOME/Library/Application Support/Snow"
PLIST="$HOME/Library/LaunchAgents/com.user.snow.plist"
cd "$(dirname "$0")"
mkdir -p "$DEST" "$HOME/Library/LaunchAgents"
swiftc -O Snow.swift -o "$DEST/Snow"
cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.user.snow</string>
  <key>ProgramArguments</key>
  <array><string>$DEST/Snow</string></array>
  <key>RunAtLoad</key><true/>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
</dict>
</plist>
PL
launchctl bootout "gui/$(id -u)/com.user.snow" 2>/dev/null || true
pkill -x Snow 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "Snow installed and running."
