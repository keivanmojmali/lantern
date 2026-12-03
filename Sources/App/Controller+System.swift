import AppKit

/// macOS integration: folder-access permission, the open panel, links and appearance.
extension Controller {
    /// Folders macOS guards with a "Files & Folders" prompt. Plans usually live in one of them.
    static let protectedFolders = ["Desktop", "Documents", "Downloads"]
    private static let privacyPanes = ["x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
                                       "x-apple.systempreferences:com.apple.preference.security"]
    private static let externalSchemes = ["http://", "https://", "mailto:"]

    /// Touching a protected folder makes macOS show its one-time prompt; if the user already said no, the
    /// listing fails with a permission error and we tell the page so it can explain how to fix it.
    func checkAccess() {
        if Env.isTest { return }
        io.async { [self] in
            let home = NSHomeDirectory()
            var denied: [String] = []
            for name in Controller.protectedFolders {
                let dir = home + "/" + name
                guard FileManager.default.fileExists(atPath: dir) else { continue }
                do { _ = try FileManager.default.contentsOfDirectory(atPath: dir) }
                catch let e as NSError {
                    let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0
                    if e.code == NSFileReadNoPermissionError || posix == Int(EPERM) || posix == Int(EACCES) { denied.append(name) }
                }
            }
            if !denied.isEmpty { Log.app.info("folder access denied: \(denied.joined(separator: ","), privacy: .public)") }
            DispatchQueue.main.async { self.js("Lantern.setAccess(\(JSON.literal(denied)))") }
        }
    }

    func openPrivacySettings() {
        for u in Controller.privacyPanes {
            if let url = URL(string: u), NSWorkspace.shared.open(url) { return }
        }
        Log.app.error("cannot open the privacy settings pane")
    }

    func openDialog() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = true; p.canChooseDirectories = true
        if p.runModal() == .OK { open(paths: p.urls.map { $0.path }, focus: true) }
    }

    /// A `file.ts:12` reference clicked in a document.
    func openRef(_ ref: String, from planPath: String) {
        guard !ref.isEmpty else { return }
        if let (f, line) = Editor.resolve(ref, planPath: planPath) { Editor.open(path: f, line: line) }
        else { toast("Can't find " + ref) }
    }

    /// A link clicked in a document: web and mail links go to the default app, links to other .md files open as tabs.
    func openURL(_ u: String, from planPath: String) {
        if Controller.externalSchemes.contains(where: u.hasPrefix) {
            if let url = URL(string: u) { NSWorkspace.shared.open(url) }
            return
        }
        let rel = u.components(separatedBy: "#")[0].removingPercentEncoding ?? u
        let abs = rel.hasPrefix("/") ? rel : ((planPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(rel)
        if rel.lowercased().hasSuffix(".md") { open(paths: [abs], focus: false) }
    }

    func applyAppearance() {
        switch SettingsDB.shared.get(.appearance) {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: NSApp.appearance = nil
        }
    }
}
