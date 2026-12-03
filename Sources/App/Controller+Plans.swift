import Foundation

/// Markdown documents: opening files and folders, watching them for changes, and their answers and comments.
extension Controller {
    static let markdownExtensions: Set<String> = ["md", "markdown"]
    /// Never scanned when a folder is opened: dependencies and hidden folders hold markdown nobody asked for.
    static let skippedFolders: Set<String> = ["node_modules"]

    func open(paths: [String], focus: Bool, done: @escaping (String, Bool) -> Void = { _, _ in }) {
        io.async { [self] in
            var files: [String] = []; var dirs: [(String, [String])] = []
            for raw in paths {
                let path = Store.resolve(raw)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { continue }
                if isDir.boolValue { dirs.append((path, scanFolder(path))) } else { files.append(path) }
            }
            DispatchQueue.main.async {
                if files.isEmpty && dirs.isEmpty { return done("not found or not readable: \(paths.joined(separator: ", "))", true) }
                done(self.finishOpen(files: files, dirs: dirs, focus: focus), false)
            }
        }
    }

    private func finishOpen(files: [String], dirs: [(String, [String])], focus: Bool) -> String {
        var firstNew: String?
        for (dir, fs) in dirs {
            folders[dir] = Set(fs)
            for f in fs { dismissed.remove(f); if addPlan(f, folder: dir, isNew: false), firstNew == nil { firstNew = f } }
        }
        for f in files { dismissed.remove(f); addPlan(f, folder: nil, isNew: false); firstNew = f }
        guard let target = firstNew ?? files.first ?? order.first, !order.isEmpty else { return "nothing to open (path not found or not readable)" }
        activate(target)
        show(focus: focus)
        return "opened \(files.count + dirs.count) path(s)"
    }

    func scanFolder(_ dir: String, depth: Int = 0) -> [String] {
        guard depth < Tuning.folderDepth else { return [] }
        let items: [String]
        do { items = try FileManager.default.contentsOfDirectory(atPath: dir) } catch {
            Log.app.error("cannot list an opened folder: \(error.localizedDescription, privacy: .public)"); return []
        }
        var out = [String]()
        for n in items.sorted() where !n.hasPrefix(".") && !Controller.skippedFolders.contains(n) {
            let full = dir + "/" + n
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: full, isDirectory: &isDir)
            if isDir.boolValue { out += scanFolder(full, depth: depth + 1) }
            else if Controller.markdownExtensions.contains((n as NSString).pathExtension.lowercased()) { out.append(full) }
        }
        return out
    }

    /// Registers a plan; its content is loaded by the next watch() tick (off the main thread).
    @discardableResult
    func addPlan(_ path: String, folder: String?, isNew: Bool) -> Bool {
        if plans[path] != nil { return false }
        var p = Plan(path: path, folder: folder); p.pendingNew = isNew
        plans[path] = p; order.append(path)
        return true
    }

    struct FileData { var content: String; var mtime: Date; var size: Int }
    static func readFile(_ path: String) -> FileData? {
        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: path), let data = fm.contents(atPath: path) else { return nil }   // nil = deleted or unreadable: the tab shows it as missing
        return FileData(content: String(decoding: data, as: UTF8.self), mtime: attrs[.modificationDate] as? Date ?? Date(), size: data.count)
    }

    func answers(_ path: String) -> [String: Answer] {
        if let a = answers[path] { return a }
        let a = Store.loadAnswers(path); answers[path] = a; return a
    }

    func notes(_ path: String) -> NoteSet {
        if let n = notes[path] { return n }
        let n = Store.loadNotes(path); notes[path] = n; return n
    }

    func saveAnswer(_ path: String, id: String, text: String, sent: Bool) {
        guard plans[path] != nil, !id.isEmpty else { return }
        var a = answers(path)
        a[id] = Answer(text: text, sent: sent, ts: Date().timeIntervalSince1970)
        answers[path] = a; Store.saveAnswers(path, a)
    }

    func saveComments(_ path: String, notes raw: Any?, submitted: Bool) {
        guard plans[path] != nil else { return }
        var n = NoteSet()
        n.notes = JSON.decode([Note].self, from: raw) ?? []
        n.submitted = submitted && !n.notes.isEmpty
        notes[path] = n; Store.saveNotes(path, n)
    }

    func push(_ path: String, isNew: Bool) {
        guard let p = plans[path] else { return }
        let saved = answers(path).mapValues { ["text": $0.text, "sent": $0.sent] as [String: Any] }
        let dict: [String: Any] = [
            "answers": saved, "comments": JSON.value(notes(path)), "path": path, "name": (path as NSString).lastPathComponent,
            "content": p.content, "missing": p.missing, "isNew": isNew, "folder": p.folder ?? "",
        ]
        js("Lantern.update(\(JSON.literal(dict)))")
    }

    /// Runs every tick: stat each open file and reload the changed ones; now and then rescan folders and git reviews.
    func watch() {
        tick += 1
        if tick % Tuning.reviewRefreshTicks == 0 { refreshReviews() }
        guard !scanning else { return }
        scanning = true
        let known = order.compactMap { plans[$0] }.map { ($0.path, $0.mtime, $0.size, $0.missing) }
        let folderSnapshot = tick % Tuning.folderScanTicks == 0 ? folders : [:]
        io.async { [self] in
            let fm = FileManager.default
            var updates: [(String, FileData?)] = []
            for (path, mtime, size, missing) in known {
                if let attrs = try? fm.attributesOfItem(atPath: path) {
                    let m = attrs[.modificationDate] as? Date ?? .distantPast
                    let sz = (attrs[.size] as? NSNumber)?.intValue ?? 0
                    if m != mtime || sz != size || missing { updates.append((path, Controller.readFile(path))) }
                } else if !missing { updates.append((path, nil)) }
            }
            var found: [(String, String)] = []
            for (dir, seen) in folderSnapshot { for f in scanFolder(dir) where !seen.contains(f) { found.append((f, dir)) } }
            DispatchQueue.main.async { self.applyWatch(updates: updates, found: found) }
        }
    }

    private func applyWatch(updates: [(String, FileData?)], found: [(String, String)]) {
        for (path, data) in updates {
            guard var p = plans[path] else { continue }
            if let d = data {
                let old = p.hash, wasMissing = p.missing
                p.content = d.content; p.mtime = d.mtime; p.size = d.size; p.missing = false; p.hash = Store.hash(d.content)
                let isNew = p.pendingNew; p.pendingNew = false
                plans[path] = p
                if p.hash != old || wasMissing { push(path, isNew: isNew) }
            } else {
                p.missing = true; plans[path] = p; push(path, isNew: false)
            }
        }
        for (f, dir) in found {
            folders[dir]?.insert(f)
            if !dismissed.contains(f) { addPlan(f, folder: dir, isNew: true) }
        }
        scanning = false
    }
}
