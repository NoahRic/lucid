#!/usr/bin/env bash
set -euo pipefail

APP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST_PATH="$HOME/Library/LaunchAgents/com.noahric.lucidwatcher.plist"
LOG_DIR="$HOME/Library/Logs/lucid-watcher"

NODE_BIN="$(command -v node)"
mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR" "$APP_DIR/data"
chmod 700 "$APP_DIR/data"

if [[ ! -d "$APP_DIR/node_modules" ]]; then
  echo "Installing Lucid Node dependencies..."
  (cd "$APP_DIR" && npm install --omit=dev)
fi

cat > "$PLIST_PATH" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.noahric.lucidwatcher</string>
  <key>ProgramArguments</key>
  <array>
    <string>${NODE_BIN}</string>
    <string>${APP_DIR}/watcher.js</string>
  </array>
  <key>WorkingDirectory</key>
  <string>${APP_DIR}</string>
  <key>EnvironmentVariables</key>
  <dict>
    <key>HOME_APNS_URL</key>
    <string>http://127.0.0.1:8790</string>
    <key>LUCID_BUNDLE_ID</key>
    <string>dev.noahric.lucidgravity</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>${LOG_DIR}/stdout.log</string>
  <key>StandardErrorPath</key>
  <string>${LOG_DIR}/stderr.log</string>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)" "$PLIST_PATH" >/dev/null 2>&1 || true
launchctl bootstrap "gui/$(id -u)" "$PLIST_PATH"
launchctl kickstart -k "gui/$(id -u)/com.noahric.lucidwatcher"

echo "✅ com.noahric.lucidwatcher LaunchAgent installed and running!"
if [[ ! -f "$APP_DIR/data/watcher-session.json" ]]; then
  echo "🔑 Sign in once so the watcher can passively poll Lucid:"
  echo "   node ${APP_DIR}/watcher.js login"
fi
