import AppKit
import ApplicationServices
import Foundation

// MARK: - Paths

let dataDirectory = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".local/share/context-switcher", isDirectory: true)

let clipboardStoreFile = dataDirectory.appendingPathComponent("clipboard-store.json")
/// Pre–v1.0.1 array-only file; migrated once into `clipboard-store.json`.
let legacyClipboardFile = dataDirectory.appendingPathComponent("clipboard.json")

// MARK: - Models

struct ClipEntry: Codable, Equatable {
    var text: String
    var captured: Date

    enum CodingKeys: String, CodingKey {
        case text, captured
    }
}

struct ClipboardStore: Codable {
    /// Last `NSPasteboard.general.changeCount` we fully processed (avoids re-processing; shared by watch + menu).
    var pasteboardChangeCount: Int
    var clips: [ClipEntry]
}

// MARK: - IO

func ensureDataDirectory() throws {
    try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
}

func loadStore() -> ClipboardStore {
    if let data = try? Data(contentsOf: clipboardStoreFile),
       let store = try? JSONDecoder().decode(ClipboardStore.self, from: data)
    {
        return store
    }
    if let data = try? Data(contentsOf: legacyClipboardFile),
       let clips = try? JSONDecoder().decode([ClipEntry].self, from: data)
    {
        let seed = ClipboardStore(
            pasteboardChangeCount: NSPasteboard.general.changeCount,
            clips: clips
        )
        try? saveStore(seed)
        try? FileManager.default.removeItem(at: legacyClipboardFile)
        return seed
    }
    return ClipboardStore(
        pasteboardChangeCount: NSPasteboard.general.changeCount,
        clips: []
    )
}

func saveStore(_ store: ClipboardStore) throws {
    try ensureDataDirectory()
    let data = try JSONEncoder().encode(store)
    try data.write(to: clipboardStoreFile, options: .atomic)
}

func loadClips() -> [ClipEntry] {
    loadStore().clips
}

/// Merge new clipboard text into the store when the system pasteboard sequence number changes.
/// Called from the LaunchAgent watcher and from `menu` so a user opening SwiftBar still captures copies
/// even when macOS restricts background pasteboard reads.
func syncPasteboardIntoStore() {
    var store = loadStore()
    let pb = NSPasteboard.general
    let current = pb.changeCount
    guard current != store.pasteboardChangeCount else { return }

    store.pasteboardChangeCount = current

    if let str = stringFromGeneralPasteboard(pb) {
        if let idx = store.clips.firstIndex(where: { $0.text == str }) {
            store.clips.remove(at: idx)
        }
        store.clips.insert(ClipEntry(text: str, captured: Date()), at: 0)
        if store.clips.count > 10 {
            store.clips = Array(store.clips.prefix(10))
        }
    }

    do {
        try saveStore(store)
    } catch {
        fputs("context-switcher: clipboard save failed: \(error.localizedDescription)\n", stderr)
    }
}

// MARK: - Clipboard watch

/// Many apps publish RTF/HTML (or NSString wrappers) without a plain `public.utf8-plain-text` flavor that
/// `string(forType: .string)` always sees — broaden extraction so the watcher actually records day‑to‑day copies.
func stringFromGeneralPasteboard(_ pb: NSPasteboard) -> String? {
    if let s = pb.string(forType: .string) {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
    }

    if let objs = pb.readObjects(forClasses: [NSString.self], options: [:]) as? [String] {
        let combined = objs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
        if !combined.isEmpty { return combined }
    }

    if let data = pb.data(forType: .rtf),
       let attributed = try? NSAttributedString(
           data: data,
           options: [.documentType: NSAttributedString.DocumentType.rtf],
           documentAttributes: nil
       )
    {
        let s = attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty { return s }
    }

    if let data = pb.data(forType: .html),
       let attributed = try? NSAttributedString(
           data: data,
           options: [.documentType: NSAttributedString.DocumentType.html],
           documentAttributes: nil
       )
    {
        let s = attributed.string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.isEmpty { return s }
    }

    return nil
}

func runWatch() throws {
    try ensureDataDirectory()
    if #available(macOS 15.4, *) {
        let behavior = NSPasteboard.general.accessBehavior
        fputs(
            "context-switcher watch: pasteboard accessBehavior=\(String(describing: behavior)) — if clips stall, set this app to “Always Allow” under System Settings → Privacy & Security → Pasteboard.\n",
            stderr
        )
    }
    let timer = Timer(timeInterval: 0.25, repeats: true) { _ in
        syncPasteboardIntoStore()
    }
    RunLoop.main.add(timer, forMode: .common)
    let app = NSApplication.shared
    app.setActivationPolicy(.prohibited)
    app.run()
}

// MARK: - Paste / copy helpers

func runPaste(index: Int) throws {
    let clips = loadClips()
    guard index >= 0, index < clips.count else {
        fputs("No clip at index \(index)\n", stderr)
        exit(1)
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(clips[index].text, forType: .string)
}

// MARK: - AppleScript

func runAppleScript(_ source: String) throws -> String {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    proc.arguments = ["-"]

    let inPipe = Pipe()
    let outPipe = Pipe()
    let errPipe = Pipe()
    proc.standardInput = inPipe
    proc.standardOutput = outPipe
    proc.standardError = errPipe

    guard let input = source.data(using: .utf8) else {
        throw NSError(domain: "AppleScript", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 script"])
    }

    try proc.run()
    try inPipe.fileHandleForWriting.write(contentsOf: input)
    try inPipe.fileHandleForWriting.close()

    proc.waitUntilExit()

    let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
    let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
    if proc.terminationStatus != 0 {
        let err = String(data: errData, encoding: .utf8) ?? ""
        throw NSError(domain: "AppleScript", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: err])
    }
    return String(data: outData, encoding: .utf8) ?? ""
}

func escapeAppleScriptString(_ s: String) -> String {
    s.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"")
}

// MARK: - Windows (Quartz + System Events)

struct WindowRow: Hashable {
    var owner: String
    var title: String
}

/// Quartz listing; window titles for other apps are often blank unless Screen Recording is granted.
func listOnScreenWindowsQuartz() -> [WindowRow] {
    guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], CGWindowID(0)) as? [[String: Any]] else {
        return []
    }

    var rows: [WindowRow] = []
    var seen = Set<WindowRow>()

    for dict in info {
        guard let layer = dict[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
        guard let bounds = dict[kCGWindowBounds as String] as? [String: Any],
              let w = bounds["Width"] as? CGFloat, w >= 80,
              let h = bounds["Height"] as? CGFloat, h >= 80
        else {
            continue
        }
        guard let owner = dict[kCGWindowOwnerName as String] as? String else { continue }
        if owner == "Window Server" || owner == "Control Center" || owner == "Notification Center" {
            continue
        }
        guard let title = dict[kCGWindowName as String] as? String, !title.isEmpty else { continue }

        let row = WindowRow(owner: owner, title: title)
        if seen.insert(row).inserted {
            rows.append(row)
        }
    }
    return rows
}

/// Preferred for v1: accurate titles + matches how we activate (requires Accessibility for `context-switcher` / `osascript`).
func listWindowsAppleScript() throws -> [WindowRow] {
    let script = """
    set delim to ASCII character 30
    set out to ""
    tell application "System Events"
      repeat with p in (every process whose background only is false)
        try
          set pn to name of p
          repeat with w in windows of p
            try
              set wt to title of w as string
              if wt is not "" then
                set out to out & pn & delim & wt & linefeed
              end if
            end try
          end repeat
        end try
      end repeat
    end tell
    return out
    """
    let raw = try runAppleScript(script)
    var rows: [WindowRow] = []
    var seen = Set<WindowRow>()
    for line in raw.split(whereSeparator: \.isNewline) {
        let s = String(line)
        guard !s.isEmpty else { continue }
        let parts = s.split(separator: "\u{1E}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { continue }
        let row = WindowRow(owner: parts[0], title: parts[1])
        if seen.insert(row).inserted {
            rows.append(row)
        }
    }
    return rows
}

func encodeHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

func decodeHex(_ hex: String) -> Data? {
    let chars = hex.filter { !$0.isWhitespace }
    guard chars.count % 2 == 0 else { return nil }
    var data = Data()
    data.reserveCapacity(chars.count / 2)
    var idx = chars.startIndex
    while idx < chars.endIndex {
        let next = chars.index(idx, offsetBy: 2)
        guard let byte = UInt8(chars[idx..<next], radix: 16) else { return nil }
        data.append(byte)
        idx = next
    }
    return data
}

func activateWindow(owner: String, title: String) throws {
    let o = escapeAppleScriptString(owner)
    let t = escapeAppleScriptString(title)
    let script = """
    tell application "System Events"
      tell process "\(o)"
        set frontmost to true
        repeat with w in windows
          try
            if (title of w as string) is "\(t)" then
              perform action "AXRaise" of w
              exit repeat
            end if
          end try
        end repeat
      end tell
    end tell
    """
    _ = try runAppleScript(script)
}

// MARK: - Browser tabs

struct BrowserTabRef {
    var browser: String // "chrome" | "safari"
    var windowIndex: Int
    var tabIndex: Int
    var title: String
}

func listChromeTabs() throws -> [BrowserTabRef] {
    let script = """
    set out to ""
    tell application "Google Chrome"
      if (count of windows) is 0 then return ""
      set wIdx to 1
      repeat with w in windows
        set tIdx to 1
        repeat with t in tabs of w
          set out to out & "chrome|" & wIdx & "|" & tIdx & "|" & (title of t) & linefeed
          set tIdx to tIdx + 1
        end repeat
        set wIdx to wIdx + 1
      end repeat
    end tell
    return out
    """
    let raw = try runAppleScript(script)
    return parseTabLines(raw, browser: "chrome")
}

func listSafariTabs() throws -> [BrowserTabRef] {
    let script = """
    set out to ""
    tell application "Safari"
      if (count of windows) is 0 then return ""
      set wIdx to 1
      repeat with w in windows
        set tIdx to 1
        repeat with t in tabs of w
          set out to out & "safari|" & wIdx & "|" & tIdx & "|" & (name of t) & linefeed
          set tIdx to tIdx + 1
        end repeat
        set wIdx to wIdx + 1
      end repeat
    end tell
    return out
    """
    let raw = try runAppleScript(script)
    return parseTabLines(raw, browser: "safari")
}

func parseTabLines(_ raw: String, browser _: String) -> [BrowserTabRef] {
    var refs: [BrowserTabRef] = []
    for line in raw.split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4,
              let w = Int(parts[1]),
              let t = Int(parts[2])
        else { continue }
        let title = parts.dropFirst(3).joined(separator: "|")
        refs.append(BrowserTabRef(browser: parts[0], windowIndex: w, tabIndex: t, title: title))
    }
    return refs
}

func activateChromeTab(windowIndex: Int, tabIndex: Int) throws {
    let script = """
    tell application "Google Chrome"
      activate
      set w to window \(windowIndex)
      set index of w to 1
      set active tab index of w to \(tabIndex)
    end tell
    """
    _ = try runAppleScript(script)
}

func activateSafariTab(windowIndex: Int, tabIndex: Int) throws {
    let script = """
    tell application "Safari"
      activate
      set w to window \(windowIndex)
      set index of w to 1
      set current tab of w to tab \(tabIndex) of w
    end tell
    """
    _ = try runAppleScript(script)
}

// MARK: - SwiftBar menu

func sanitizeMenuTitle(_ s: String, maxLen: Int = 72) -> String {
    var t = s.replacingOccurrences(of: "|", with: "·")
    t = t.replacingOccurrences(of: "\n", with: " ")
    if t.count > maxLen {
        t = String(t.prefix(maxLen)) + "…"
    }
    return t
}

/// SwiftBar passes `param1=…` as subsequent argv entries after the executable.
func swiftBarLine(title: String, executable: String, arguments: [String]) {
    let safe = sanitizeMenuTitle(title)
    var meta = "bash=\(executable)"
    for (idx, arg) in arguments.enumerated() {
        meta += " param\(idx + 1)=\(arg)"
    }
    print("\(safe) | \(meta) terminal=false refresh=true")
}

func binaryPath() -> String {
    if let env = ProcessInfo.processInfo.environment["CONTEXT_SWITCHER_BIN"], !env.isEmpty {
        return URL(fileURLWithPath: env).resolvingSymlinksInPath().path
    }
    let raw = CommandLine.arguments[0]
    if raw.hasPrefix("/") {
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath().path
    }
    let cwd = FileManager.default.currentDirectoryPath
    return URL(fileURLWithPath: cwd).appendingPathComponent(raw).resolvingSymlinksInPath().path
}

func runMenu() throws {
    let bin = binaryPath()

    syncPasteboardIntoStore()
    let clips = loadClips()
    swiftBarLine(title: "Ctx · \(clips.count) clips", executable: bin, arguments: ["menu"])

    print("---")

    if clips.isEmpty {
        print("No clipboard history yet")
        print("Run the clip watcher LaunchAgent (see README)")
    } else {
        for i in clips.indices {
            let preview = sanitizeMenuTitle(clips[i].text, maxLen: 56)
            swiftBarLine(title: "📋 \(i + 1). \(preview)", executable: bin, arguments: ["paste", "\(i)"])
        }
    }

    print("---")

    var chromeTabs: [BrowserTabRef] = []
    do {
        chromeTabs = try listChromeTabs()
    } catch {
        print("Chrome tabs (Google Chrome not running?)")
    }
    if !chromeTabs.isEmpty {
        for tab in chromeTabs.prefix(40) {
            let title = "🅒 \(sanitizeMenuTitle(tab.title, maxLen: 64))"
            swiftBarLine(
                title: title,
                executable: bin,
                arguments: ["tab", "chrome", "\(tab.windowIndex)", "\(tab.tabIndex)"]
            )
        }
    }

    var safariTabs: [BrowserTabRef] = []
    do {
        safariTabs = try listSafariTabs()
    } catch {
        print("Safari tabs (Safari not running?)")
    }
    if !safariTabs.isEmpty {
        for tab in safariTabs.prefix(40) {
            let title = "🅢 \(sanitizeMenuTitle(tab.title, maxLen: 64))"
            swiftBarLine(
                title: title,
                executable: bin,
                arguments: ["tab", "safari", "\(tab.windowIndex)", "\(tab.tabIndex)"]
            )
        }
    }

    if chromeTabs.isEmpty, safariTabs.isEmpty {
        print("No browser tabs (open Chrome or Safari)")
    }

    print("---")

    let wins: [WindowRow] = {
        if let ax = try? listWindowsAppleScript(), !ax.isEmpty {
            return ax
        }
        return listOnScreenWindowsQuartz()
    }()

    if wins.isEmpty {
        print("No windows found (grant Accessibility to this binary in Privacy & Security)")
    } else {
        for w in wins.prefix(35) {
            let title = "🪟 \(w.owner): \(sanitizeMenuTitle(w.title, maxLen: 56))"
            let payload = "\(w.owner)\u{1E}\(w.title)"
            guard let payloadData = payload.data(using: .utf8) else { continue }
            let hex = encodeHex(payloadData)
            swiftBarLine(title: title, executable: bin, arguments: ["win1", hex])
        }
    }
}

// MARK: - CLI

enum Command {
    case watch
    case menu
    case paste(Int)
    case tab(browser: String, window: Int, tab: Int)
    case win1(owner: String, title: String)
}

func parseCommand(_ args: [String]) -> Command? {
    guard args.count > 1 else { return nil }
    switch args[1] {
    case "watch":
        return .watch
    case "menu":
        return .menu
    case "paste":
        guard args.count > 2, let i = Int(args[2]) else { return nil }
        return .paste(i)
    case "tab":
        guard args.count >= 5 else { return nil }
        let browser = args[2].lowercased()
        guard let w = Int(args[3]), let t = Int(args[4]) else { return nil }
        return .tab(browser: browser, window: w, tab: t)
    case "win1":
        guard args.count > 2,
              let data = decodeHex(args[2]),
              let decoded = String(data: data, encoding: .utf8)
        else {
            return nil
        }
        let parts = decoded.split(separator: "\u{1E}", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        return .win1(owner: parts[0], title: parts[1])
    default:
        return nil
    }
}

func printUsage() {
    let msg = """
    Usage:
      context-switcher watch              # Run clipboard recorder (LaunchAgent)
      context-switcher menu               # Print SwiftBar menu to stdout
      context-switcher paste <index>      # Copy clip index to clipboard (0-based)
      context-switcher tab chrome|safari <win> <tab>
      context-switcher win1 <hex>      # UTF-8 owner + RS + title (internal)
    """
    print(msg)
}

@main
struct Main {
    static func main() {
        if CommandLine.arguments.count > 1, CommandLine.arguments[1] == "debugwin" {
            do {
                let rows = try listWindowsAppleScript()
                print("count=\(rows.count)")
                for row in rows.prefix(8) {
                    print("\(row.owner) — \(row.title)")
                }
            } catch {
                fputs("debugwin error: \(error.localizedDescription)\n", stderr)
                exit(1)
            }
            return
        }

        guard let cmd = parseCommand(CommandLine.arguments) else {
            printUsage()
            exit(1)
        }
        do {
            switch cmd {
            case .watch:
                try runWatch()
            case .menu:
                try runMenu()
            case let .paste(i):
                try runPaste(index: i)
            case let .tab(browser, w, t):
                switch browser {
                case "chrome":
                    try activateChromeTab(windowIndex: w, tabIndex: t)
                case "safari":
                    try activateSafariTab(windowIndex: w, tabIndex: t)
                default:
                    fputs("Unknown browser \(browser)\n", stderr)
                    exit(1)
                }
            case let .win1(owner, title):
                try activateWindow(owner: owner, title: title)
            }
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}
