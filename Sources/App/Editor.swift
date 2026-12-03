import AppKit

/// Resolves `file.ts:123` references and opens files in the user's editor.
enum Editor {
    /// How far up from the document's folder a relative reference is looked for.
    private static let searchDepth = 8
    /// Source folders tried at each level, so `Foo.swift:12` finds `Sources/Foo.swift`.
    private static let sourceDirs = ["src", "Sources", "app", "lib"]
    private static let vscodeCLIs = ["/opt/homebrew/bin/code", "/usr/local/bin/code"]

    static func resolve(_ ref: String, planPath: String) -> (String, Int?)? {
        var name = ref; var line: Int?
        if let r = ref.range(of: #":(\d+)(-\d+)?$"#, options: .regularExpression) {
            let tail = ref[r].dropFirst()
            line = Int(tail.split(separator: "-").first ?? "")
            name = String(ref[ref.startIndex..<r.lowerBound])
        }
        let fm = FileManager.default
        if name.hasPrefix("/") { return fm.fileExists(atPath: name) ? (name, line) : nil }
        var dir = (planPath as NSString).deletingLastPathComponent
        for _ in 0..<searchDepth {
            let cand = dir + "/" + name
            if fm.fileExists(atPath: cand) { return (cand, line) }
            for sub in sourceDirs where fm.fileExists(atPath: dir + "/" + sub + "/" + name) { return (dir + "/" + sub + "/" + name, line) }
            let parent = (dir as NSString).deletingLastPathComponent
            if parent == dir { break }
            dir = parent
        }
        return nil
    }

    /// Single-quote `s` for a POSIX shell, so a path with spaces or quotes stays one argument.
    static func shellQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Open with the `editor` setting (a shell template with {path} and {line}), else VS Code's CLI, else the default app.
    static func open(path: String, line: Int?) {
        let template = SettingsDB.shared.get(.editor)
        if !template.isEmpty {
            let cmd = template.replacingOccurrences(of: "{path}", with: shellQuote(path)).replacingOccurrences(of: "{line}", with: String(line ?? 1))
            return run("/bin/zsh", ["-lc", cmd])
        }
        if let code = vscodeCLIs.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            return run(code, ["-g", "\(path):\(line ?? 1)"])
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    private static func run(_ exe: String, _ args: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        do { try p.run() } catch { Log.app.error("cannot start the editor: \(error.localizedDescription, privacy: .public)") }
    }
}
