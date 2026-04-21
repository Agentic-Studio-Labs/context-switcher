#!/usr/bin/env bash
# <bitbar.title>Context Switcher</bitbar.title>
# <bitbar.version>v1.0.0</bitbar.version>
# <bitbar.author>jm</bitbar.author>
# <bitbar.desc>Recent clips, Chrome/Safari tabs, and windows (SwiftBar v1).</bitbar.desc>
# <bitbar.dependencies>context-switcher</bitbar.dependencies>
# <swiftbar.hideAbout>false</swiftbar.hideAbout>
# <swiftbar.hideRunInTerminal>true</swiftbar.hideRunInTerminal>

set -euo pipefail

BIN="${CONTEXT_SWITCHER_BIN:-$HOME/.local/bin/context-switcher}"

if [[ ! -x "$BIN" ]]; then
  echo "Ctx · install"
  echo "---"
  echo "Run install.sh and set CONTEXT_SWITCHER_BIN if needed"
  exit 0
fi

exec "$BIN" menu
