#!/bin/bash
# Stops Snow and removes it.
launchctl bootout "gui/$(id -u)/com.user.snow" 2>/dev/null || true
pkill -x Snow 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/com.user.snow.plist"
rm -rf "$HOME/Library/Application Support/Snow"
echo "Snow removed."
