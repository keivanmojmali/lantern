import Foundation

/// Everything the review view needs to know about a repo. Built on the io queue, never on the main thread.
struct ReviewData {
    var repo = ""
    var branch = ""
    var baseLabel = ""        // what the branch is measured against, e.g. origin/main
    var baseNote = ""         // set when nothing is committed ahead of the base
    var mergeBase = ""        // where the branch left the base: the old side of the All code and Committed diffs
    var pushedLabel = ""      // the branch's pushed state, e.g. origin/feat/x; empty when it was never pushed
    var pushedBase = ""       // the old side of the Pushed diff
    var ahead = 0             // commits on the branch since the merge base
    var unpushed = 0          // of those, commits not in pushedLabel yet
    var wip = 0               // files with uncommitted changes (untracked included)
    var sig = ""
}

/// Read-only git. Never writes to the repo: GIT_OPTIONAL_LOCKS=0 keeps `status` from touching the index while Claude commits.
enum Git {
    static let emptyTree = "4b825dc642cb6eb9a060e54bf8d69288fbee4904"
    /// Tried in order when the repo has no origin/HEAD (`git remote set-head origin --auto` sets one).
    static let defaultBranchCandidates = ["origin/main", "origin/master", "origin/develop", "origin/trunk", "main", "master"]
    /// Output past this is dropped (and the pane says so): a huge generated diff must not freeze the web view.
    static let maxOutputBytes = 4_000_000
    /// The All code view stops adding untracked files at this many files or bytes.
    static let maxUntrackedFiles = 60
    static let maxWipBytes = 3_000_000
    /// The refresh fingerprint stats at most this many changed files (each stat is cheap, but not free).
    static let maxSignatureFiles = 5000
    static let contextLines = 4
    private static let gitPath = "/usr/bin/git"

    struct Output { var out: String; var code: Int32; var truncated: Bool }

    @discardableResult
    static func run(_ args: [String], in dir: String, maxBytes: Int = maxOutputBytes) -> Output {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: gitPath)
        p.arguments = ["--no-pager", "-c", "core.quotepath=false", "-C", dir] + args
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"; env["GIT_TERMINAL_PROMPT"] = "0"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch {
            Log.git.error("cannot start git: \(error.localizedDescription, privacy: .public)")
            return Output(out: "", code: -1, truncated: false)
        }
        var data = Data(); var truncated = false
        while true {
            let chunk = pipe.fileHandleForReading.availableData
            if chunk.isEmpty { break }
            if data.count < maxBytes { data.append(chunk) } else { truncated = true }   // keep draining so git never blocks on a full pipe
        }
        p.waitUntilExit()
        return Output(out: String(decoding: data, as: UTF8.self), code: p.terminationStatus, truncated: truncated)
    }

    static func line(_ args: [String], in dir: String) -> String? {
        let r = run(args, in: dir)
        let t = r.out.trimmingCharacters(in: .whitespacesAndNewlines)
        return r.code == 0 && !t.isEmpty ? t : nil
    }

    static func exists(_ ref: String, in dir: String) -> Bool {
        line(["rev-parse", "--verify", "--quiet", ref + "^{commit}"], in: dir) != nil
    }

    static func count(_ range: String, in dir: String) -> Int {
        line(["rev-list", "--count", range], in: dir).flatMap { Int($0) } ?? 0
    }

    /// The paths in `git status --porcelain -z` output. A rename or copy entry is followed by its old path, which is skipped.
    static func statusPaths(_ z: String) -> [String] {
        var out: [String] = []
        var skipNext = false
        for e in z.split(separator: "\0", omittingEmptySubsequences: true) {
            if skipNext { skipNext = false; continue }
            guard e.count > 3 else { continue }
            let code = e.prefix(2)
            out.append(String(e.dropFirst(3)))
            if code.contains("R") || code.contains("C") { skipNext = true }
        }
        return out
    }

    /// Cheap fingerprint of "has anything the review shows changed": HEAD, the remote refs (push state), and every
    /// changed file's size and modification time, so editing a file that was already modified still counts.
    static func signature(_ repo: String) -> String {
        let head = line(["rev-parse", "HEAD"], in: repo) ?? ""
        let status = run(["status", "--porcelain", "-z", "--untracked-files=all"], in: repo).out
        let remotes = run(["for-each-ref", "--format=%(objectname)", "refs/remotes"], in: repo).out
        var stats = ""
        for path in statusPaths(status).prefix(maxSignatureFiles) {
            let a = try? FileManager.default.attributesOfItem(atPath: repo + "/" + path)
            let size = (a?[.size] as? NSNumber)?.int64Value ?? -1
            let mtime = (a?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            stats += "\(path)\t\(size)\t\(mtime)\n"
        }
        return Store.hash(head + "\n" + status + "\n" + remotes + "\n" + stats)
    }

    /// Where the branch has been pushed: its push destination, else the same-named branch on origin. Nil when it was
    /// never pushed, or when that ref is the base itself (on the default branch, nothing is "pushed on this branch").
    static func pushedRef(in top: String, branch: String, baseLabel: String) -> String? {
        var cands: [String] = []
        if let p = line(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{push}"], in: top) { cands.append(p) }
        if branch != "HEAD" { cands.append("origin/" + branch) }
        return cands.first { $0 != baseLabel && exists($0, in: top) }
    }

    /// Resolve what to review. `base` overrides the automatic choice (merge-base with the default branch).
    static func load(repo raw: String, base: String?) -> (ReviewData?, String) {
        guard let topRaw = line(["rev-parse", "--show-toplevel"], in: raw) else { return (nil, "not a git repository: \(raw)") }
        let top = Store.resolve(topRaw)   // same spelling the CLI uses (it strips /private), so keys match what the user passes
        guard let head = line(["rev-parse", "HEAD"], in: top) else { return (nil, "no commits yet in \(top)") }
        var d = ReviewData(); d.repo = top
        d.branch = line(["rev-parse", "--abbrev-ref", "HEAD"], in: top) ?? "HEAD"

        var baseRef = ""
        if let b = base, !b.isEmpty {
            guard exists(b, in: top) else { return (nil, "unknown base ref: \(b)") }
            baseRef = b; d.baseLabel = b; d.mergeBase = line(["merge-base", b, "HEAD"], in: top) ?? b
        } else {
            // origin/HEAD is the repo's declared default branch: trust it alone, so a stale origin/main can't win.
            let declared = line(["symbolic-ref", "--short", "refs/remotes/origin/HEAD"], in: top)
            let cands = declared.map { [$0] } ?? defaultBranchCandidates
            // Several defaults can exist (a stale origin/main next to the real one): take the one with the fewest commits ahead.
            var best: (label: String, mb: String, n: Int)?
            for c in cands where exists(c, in: top) {
                guard let mb = line(["merge-base", c, "HEAD"], in: top), mb != head else { continue }
                let n = count("\(mb)..HEAD", in: top)
                if n < (best?.n ?? .max) { best = (c, mb, n) }
            }
            if best == nil, exists("@{u}", in: top), let mb = line(["merge-base", "@{u}", "HEAD"], in: top), mb != head {
                best = (line(["rev-parse", "--abbrev-ref", "@{u}"], in: top) ?? "@{u}", mb, 0)
            }
            if let b = best { baseRef = b.label; d.baseLabel = b.label; d.mergeBase = b.mb }
            else {   // on the default branch with nothing committed ahead: only uncommitted work is new
                let label = cands.first { exists($0, in: top) }
                baseRef = label ?? ""; d.baseLabel = label ?? "HEAD"; d.mergeBase = head
                d.baseNote = "Nothing is committed ahead of \(d.baseLabel), so only uncommitted changes show."
            }
        }

        d.ahead = d.mergeBase == head ? 0 : count("\(d.mergeBase)..HEAD", in: top)
        if let p = pushedRef(in: top, branch: d.branch, baseLabel: d.baseLabel) {
            d.pushedLabel = p
            d.pushedBase = (baseRef.isEmpty ? nil : line(["merge-base", baseRef, p], in: top)) ?? d.mergeBase
            d.unpushed = count("\(p)..HEAD", in: top)
        } else {
            d.unpushed = d.ahead
        }
        d.wip = statusPaths(run(["status", "--porcelain", "-z", "--untracked-files=all"], in: top).out).count
        d.sig = signature(top)
        return (d, "")
    }

    struct Patch { var patch: String; var truncated: Bool; var error: String; var untracked: [String] = [] }

    /// The unified diff for one scope. `ignoreWhitespace` is git's -w, for reviewing a change that also re-indented code.
    /// - all: the working tree against the merge base (committed, staged, unstaged), plus untracked files.
    /// - committed: HEAD against the merge base.
    /// - pushed: the pushed branch against where it left the base. Empty (no error) when the branch was never pushed.
    static func patch(_ d: ReviewData, scope: ReviewScope, ignoreWhitespace: Bool = false) -> Patch {
        let common = ["--no-color", "--no-ext-diff", "-M", "-U\(contextLines)"] + (ignoreWhitespace ? ["-w"] : [])
        switch scope {
        case .committed:
            let r = run(["diff"] + common + [d.mergeBase, "HEAD"], in: d.repo)
            return Patch(patch: r.out, truncated: r.truncated, error: r.code == 0 ? "" : "git diff failed")
        case .pushed:
            guard !d.pushedLabel.isEmpty else { return Patch(patch: "", truncated: false, error: "") }
            let r = run(["diff"] + common + [d.pushedBase, d.pushedLabel], in: d.repo)
            return Patch(patch: r.out, truncated: r.truncated, error: r.code == 0 ? "" : "git diff failed")
        case .all:
            var r = run(["diff"] + common + [d.mergeBase], in: d.repo)
            if r.code != 0 { return Patch(patch: "", truncated: false, error: "git diff failed") }
            var out = r.out, trunc = r.truncated
            let untracked = run(["ls-files", "--others", "--exclude-standard"], in: d.repo).out.split(separator: "\n").map(String.init)
            if untracked.count > maxUntrackedFiles { trunc = true }
            var shown: [String] = []
            for f in untracked.prefix(maxUntrackedFiles) {
                if out.utf8.count >= maxWipBytes { trunc = true; break }
                r = run(["diff", "--no-index"] + common + ["--", "/dev/null", f], in: d.repo)   // exits 1 when files differ: that is the normal case
                out += r.out; trunc = trunc || r.truncated; shown.append(f)
            }
            return Patch(patch: out, truncated: trunc, error: "", untracked: shown)
        }
    }
}
