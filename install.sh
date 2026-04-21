#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST_BIN="${DEST_BIN:-$HOME/.local/bin/context-switcher}"
PLIST="$HOME/Library/LaunchAgents/com.contextswitcher.clipboard.plist"
PLUGIN_DIR="${PLUGIN_DIR:-$HOME/swiftbar-plugins}"

echo "Building release…"
(cd "$ROOT" && swift build -c release)

mkdir -p "$(dirname "$DEST_BIN")"
cp -f "$ROOT/.build/release/context-switcher" "$DEST_BIN"
chmod +x "$DEST_BIN"
echo "Installed binary: $DEST_BIN"

mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>com.contextswitcher.clipboard</string>
  <key>ProgramArguments</key>
  <array>
    <string>$DEST_BIN</string>
    <string>watch</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
</dict>
</plist>
EOF

launchctl bootout "gui/$(id -u)/com.contextswitcher.clipboard" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$PLIST"
launchctl enable "gui/$(id -u)/com.contextswitcher.clipboard"
echo "LaunchAgent loaded: $PLIST"

mkdir -p "$PLUGIN_DIR"
install -m 0755 "$ROOT/swiftbar/context-switcher.2m.sh" "$PLUGIN_DIR/context-switcher.2m.sh"
echo "SwiftBar plugin: $PLUGIN_DIR/context-switcher.2m.sh"

echo ""
echo "Next:"
echo "  1. SwiftBar → Open Plugin Folder… → confirm $PLUGIN_DIR is used (or add plugin path)."
echo "  2. SwiftBar → Refresh All."
echo "  3. System Settings → Privacy & Security → Accessibility → add: $DEST_BIN"
echo "  4. First clipboard capture may require restarting the watcher: launchctl kickstart -k gui/\$(id -u)/com.contextswitcher.clipboard"
