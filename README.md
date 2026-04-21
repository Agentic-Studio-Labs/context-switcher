# Context Switcher (SwiftBar v1)

Menu-bar helper for **last 10 text clips**, **Chrome + Safari tabs**, and **visible windows** with one click. Built for [SwiftBar](https://github.com/swiftbar/SwiftBar).

## Install

```bash
cd ~/Projects/context-switcher   # or your clone path
chmod +x install.sh
./install.sh
```

This will:

- Build a release binary with `swift build -c release`
- Copy it to `~/.local/bin/context-switcher`
- Install a LaunchAgent that runs `context-switcher watch` (clipboard ring buffer → `~/.local/share/context-switcher/clipboard.json`)
- Copy the SwiftBar plugin to `~/swiftbar-plugins/context-switcher.2m.sh` (about every **2 minutes**; opening the menu still runs immediately)

Override destinations if you want:

```bash
DEST_BIN="$HOME/bin/context-switcher" PLUGIN_DIR="$HOME/my-plugins" ./install.sh
```

## SwiftBar

1. Ensure SwiftBar’s plugin folder includes `context-switcher.2m.sh` (or symlink it).
2. **Refresh All** in SwiftBar.

The `.2m.sh` suffix asks SwiftBar to refresh about every 2 minutes. Opening the menu always runs the script immediately.

## macOS permissions

- **Accessibility** (for window list + window focus, and for AppleScript driving System Events): add `~/.local/bin/context-switcher` under *System Settings → Privacy & Security → Accessibility*.
- **Automation**: the first time you switch Safari/Chrome tabs, macOS may prompt to allow Terminal/SwiftBar to control those apps — approve it.

Clipboard history does **not** require Accessibility; it uses the pasteboard watcher only.

## Security note

Clipboard history is stored in plain text on disk (`~/.local/share/context-switcher/clipboard.json`). Do not copy secrets if you are uncomfortable with that, or pause the LaunchAgent when handling sensitive data:

```bash
launchctl bootout gui/$(id -u)/com.contextswitcher.clipboard
```

## Performance

The menu runs several AppleScripts sequentially; on a busy desktop it can take **~15–20s** to render. If that feels heavy, increase the refresh interval by renaming the plugin (for example `context-switcher.5m.sh` per SwiftBar’s `{name}.{time}.sh` rules) or add a `<swiftbar.schedule>…</swiftbar.schedule>` cron line.

## Manual commands

```text
~/.local/bin/context-switcher menu      # SwiftBar output
~/.local/bin/context-switcher watch     # Clipboard daemon (normally via LaunchAgent)
~/.local/bin/context-switcher paste 0   # Copy clip 0 to the pasteboard
~/.local/bin/context-switcher debugwin  # Print window rows (troubleshooting)
```

## Troubleshooting

### Clipboard list stays empty or never grows

1. **Pasteboard / clipboard privacy (when Apple shows it):** In **System Settings → Privacy & Security**, look for **Paste from Other Apps** (Apple’s UI name — not always labeled “Pasteboard”). You can open it directly with:
   `open "x-apple.systempreferences:com.apple.preference.security?Privacy_Pasteboard"`
   Set **`context-switcher`** to **Allow** if it appears. **The list often only shows apps after they’ve tried to read the clipboard.** On some macOS versions this pane is hidden or off until a future update — if you never see it, rely on opening the SwiftBar menu after copying (the menu run syncs the clipboard too).
2. **Menu capture:** Opening the SwiftBar menu runs a sync too, so copies made just before you open the menu should still appear even if the background watcher is restricted.
3. Confirm the watcher is running: `launchctl print "gui/$(id -u)/com.contextswitcher.clipboard"` — look for `state = running`.
4. Restart after updates: `launchctl kickstart -k "gui/$(id -u)/com.contextswitcher.clipboard"`.
5. Data file (v1.0.1+): `~/.local/share/context-switcher/clipboard-store.json` (older installs used `clipboard.json`, which is migrated automatically).
6. **Image‑only** copies are still ignored; RTF/HTML/plain text are supported.

## Limits (v1)

- Browsers: **Google Chrome** and **Safari** only for tab rows.
- Clipboard: **plain text** only.
- Firefox / Arc / etc.: window rows may appear, but there is no dedicated tab integration yet.
