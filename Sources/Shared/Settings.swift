import Foundation
import SQLite3

/// Local preferences in a small SQLite file under `LPaths.home`. Unknown keys fall back to `defaults`.
final class SettingsDB {
    enum Key: String, CaseIterable {
        case theme           // a Theme id; system follows macOS (see Theme)
        case dataFolder      // empty = LPaths.home
        case editor          // optional open-in-editor template, e.g. `code -g {path}:{line}`
        case diffView        // unified | split
        case diffWhitespace  // show | hide
        case wrap            // on | off: wrap long lines in code blocks and diffs instead of scrolling sideways
        case zoom            // page zoom factor, 1 = 100% (see Zoom)
        case diffSplit       // split view: where the divider sits, in percent of the file's width
        case reviewTree      // on | off: the git review's file tree column is shown
        case reviewTreeWidth // the git review's file tree column, in CSS pixels
    }

    static let shared = SettingsDB()
    static let defaults: [Key: String] = [
        .theme: Theme.system.id, .dataFolder: "", .editor: "", .diffView: "unified", .diffWhitespace: "show", .wrap: "off", .zoom: "1",
        .diffSplit: "50", .reviewTree: "on", .reviewTreeWidth: "260",
    ]
    /// The keys the web view may change (and the values it may set). Anything else coming over the bridge is refused.
    static let webWritable: [Key: Set<String>] = [
        .diffView: ["unified", "split"], .diffWhitespace: ["show", "hide"], .wrap: ["on", "off"], .reviewTree: ["on", "off"],
    ]
    /// The numeric keys the web view may change, and their range: sizes the user drags in the page. The page clamps to
    /// the same ranges (`D.LAYOUT` in diff.js), so a value outside them is not from Lantern's own UI and is refused.
    static let webNumeric: [Key: ClosedRange<Double>] = [.diffSplit: 20...80, .reviewTreeWidth: 160...600]

    /// Whether the web view may set key `k` to `v`.
    static func webAccepts(_ k: Key, _ v: String) -> Bool {
        if let allowed = webWritable[k] { return allowed.contains(v) }
        if let range = webNumeric[k], let d = Double(v), d.isFinite { return range.contains(d) }
        return false
    }

    private var db: OpaquePointer?
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)   // SQLITE_TRANSIENT: sqlite copies the bound string

    init() {
        do { try FileManager.default.createDirectory(atPath: LPaths.home, withIntermediateDirectories: true) } catch {
            Log.store.error("cannot create the Lantern home: \(error.localizedDescription, privacy: .public)")
        }
        guard sqlite3_open(LPaths.settingsDB, &db) == SQLITE_OK else {
            Log.store.error("cannot open settings db: \(self.lastError, privacy: .public)"); return
        }
        if sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)", nil, nil, nil) != SQLITE_OK {
            Log.store.error("cannot create settings table: \(self.lastError, privacy: .public)")
        }
    }

    private var lastError: String { db.map { String(cString: sqlite3_errmsg($0)) } ?? "no database" }

    func all() -> [Key: String] {
        var out = SettingsDB.defaults
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        guard sqlite3_prepare_v2(db, "SELECT key, value FROM settings", -1, &st, nil) == SQLITE_OK else {
            Log.store.error("settings read failed: \(self.lastError, privacy: .public)"); return out
        }
        while sqlite3_step(st) == SQLITE_ROW {
            guard let k = sqlite3_column_text(st, 0), let v = sqlite3_column_text(st, 1),
                  let key = Key(rawValue: String(cString: k)) else { continue }   // rows from older versions (tabs, vim) are ignored
            out[key] = String(cString: v)
        }
        return out
    }

    func get(_ k: Key) -> String { all()[k] ?? "" }

    func set(_ k: Key, _ v: String) {
        var st: OpaquePointer?
        defer { sqlite3_finalize(st) }
        guard sqlite3_prepare_v2(db, "INSERT INTO settings(key,value) VALUES(?1,?2) ON CONFLICT(key) DO UPDATE SET value=?2", -1, &st, nil) == SQLITE_OK else {
            Log.store.error("settings write failed: \(self.lastError, privacy: .public)"); return
        }
        sqlite3_bind_text(st, 1, k.rawValue, -1, SettingsDB.transient)
        sqlite3_bind_text(st, 2, v, -1, SettingsDB.transient)
        if sqlite3_step(st) != SQLITE_DONE { Log.store.error("settings write failed: key=\(k.rawValue, privacy: .public) \(self.lastError, privacy: .public)") }
    }

    /// The settings the web UI renders with, as a plain dictionary for the bridge.
    var webValues: [String: String] {
        let a = all()
        let keys = Array(SettingsDB.webWritable.keys) + Array(SettingsDB.webNumeric.keys)
        return Dictionary(uniqueKeysWithValues: keys.map { ($0.rawValue, a[$0] ?? "") })
    }

    /// Apply a setting coming from the web view, if it is one the web may change. Returns whether it was accepted.
    @discardableResult
    func setFromWeb(_ rawKey: String, _ value: String) -> Bool {
        guard let k = Key(rawValue: rawKey), SettingsDB.webAccepts(k, value) else {
            Log.web.error("refused setting from web: key=\(rawKey, privacy: .public)"); return false
        }
        set(k, value); return true
    }
}
