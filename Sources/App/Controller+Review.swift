import Foundation

/// Git review tabs: the branch's changed files, their diffs, and the user's line comments with their threads.
/// A review's tab key is "git:<repo top-level path>"; its state is saved under that key in the data folder.
extension Controller {
    static let reviewPrefix = "git:"

    func reviewState(_ key: String) -> ReviewState {
        if let s = reviewStates[key] { return s }
        let s = Store.loadReview(key); reviewStates[key] = s; return s
    }

    /// Open (or refresh) the review of `repo`, showing `scope` (all code when nil). Replies with a one-line summary or an error.
    func openReview(repo: String, base: String?, scope: ReviewScope?, file: String?, focus: Bool, reply: @escaping IPCServer.Reply) {
        io.async { [self] in
            let (data, err) = Git.load(repo: repo, base: base)
            DispatchQueue.main.async {
                guard let d = data else { return reply(["error": err]) }
                let key = Controller.reviewPrefix + d.repo
                let sc = scope ?? .fallback
                self.reviews[key] = Review(data: d, baseArg: base)
                _ = self.reviewState(key)
                self.dismissed.remove(key)
                if !self.order.contains(key) { self.order.append(key) }
                self.pushReview(key, scope: sc, file: file)
                self.activate(key)
                self.show(focus: focus)
                reply(["message": Controller.reviewSummary(d, scope: sc)])
            }
        }
    }

    /// "reviewing feat/x vs origin/main: 3 commits (1 not pushed), 2 uncommitted files; showing all code"
    static func reviewSummary(_ d: ReviewData, scope: ReviewScope) -> String {
        func n(_ k: Int, _ w: String) -> String { "\(k) \(w)\(k == 1 ? "" : "s")" }
        var parts = [n(d.ahead, "commit") + (d.ahead > 0 && d.unpushed > 0 ? " (\(d.unpushed) not pushed)" : "")]
        if d.wip > 0 { parts.append(n(d.wip, "uncommitted file")) }
        let shows: [ReviewScope: String] = [.all: "all code", .committed: "committed code", .pushed: "pushed code"]
        return "reviewing \(d.branch) vs \(d.baseLabel): \(parts.joined(separator: ", ")); showing \(shows[scope] ?? scope.rawValue)"
    }

    /// Send the review to the web. `scope` and `file` are set only when Claude or the user asked for them; a refresh
    /// leaves them empty so the open view keeps its place.
    func pushReview(_ key: String, scope: ReviewScope? = nil, file: String? = nil) {
        guard let r = reviews[key] else { return }
        let st = reviewState(key), d = r.data
        let dict: [String: Any] = [
            "path": key, "name": "⎇ " + (d.repo as NSString).lastPathComponent, "repo": d.repo, "branch": d.branch,
            "base": d.baseLabel, "baseNote": d.baseNote, "pushed": d.pushedLabel, "ahead": d.ahead, "unpushed": d.unpushed,
            "wip": d.wip, "sig": d.sig,
            "notes": JSON.value(st.notes), "filesSeen": st.filesSeen ?? [], "submitted": st.submitted,
            "scope": scope?.rawValue ?? "", "file": file ?? "",
        ]
        js("Lantern.review(\(JSON.literal(dict)))")
    }

    /// Send only the comments (after Claude replied), so the open diff keeps its place.
    func pushReviewNotes(_ key: String) {
        guard reviews[key] != nil else { return }
        let st = reviewState(key)
        js("Lantern.reviewNotes(\(JSON.literal(key)), \(JSON.literal(["notes": JSON.value(st.notes), "submitted": st.submitted] as [String: Any])))")
    }

    /// Has HEAD, the working tree or the remote moved? Then reload (Claude edited or committed, or you pushed).
    func refreshReviews() {
        guard !reviewing, !reviews.isEmpty else { return }
        reviewing = true
        let items = reviews.map { ($0.key, $0.value.data.repo, $0.value.baseArg, $0.value.data.sig) }
        io.async { [self] in
            var changed: [(String, ReviewData)] = []
            for (k, repo, base, sig) in items where Git.signature(repo) != sig {
                let (d, err) = Git.load(repo: repo, base: base)
                if let d = d { changed.append((k, d)) } else { Log.git.error("review refresh failed: \(err, privacy: .public)") }
            }
            DispatchQueue.main.async {
                for (k, d) in changed where self.reviews[k] != nil { self.reviews[k]?.data = d; self.pushReview(k) }
                self.reviewing = false
            }
        }
    }

    /// The web asked for one scope's diff. `ws` and `sig` are echoed back so a reply for an old whitespace mode or an
    /// older state of the repo can be dropped.
    func loadReviewDiff(_ key: String, scope raw: String, ignoreWhitespace: Bool) {
        guard let r = reviews[key], let scope = ReviewScope(rawValue: raw) else { return }
        let d = r.data
        io.async { [self] in
            let out = Git.patch(d, scope: scope, ignoreWhitespace: ignoreWhitespace)
            if !out.error.isEmpty { Log.git.error("diff failed: \(out.error, privacy: .public)") }
            let payload: [String: Any] = ["patch": out.patch, "truncated": out.truncated, "error": out.error, "untracked": out.untracked,
                                          "ws": ignoreWhitespace ? "hide" : "show", "sig": d.sig]
            DispatchQueue.main.async { self.js("Lantern.reviewDiff(\(JSON.literal(key)), \(JSON.literal(raw)), \(JSON.literal(payload)))") }
        }
    }

    /// The web saved its comments / viewed marks. Replies Claude added meanwhile are kept (see ReviewState.merge).
    func saveReviewState(_ key: String, _ msg: [String: Any]) {
        guard reviews[key] != nil else { return }
        let body: [String: Any] = ["notes": msg["notes"] ?? [], "submitted": msg["submitted"] ?? false, "filesSeen": msg["filesSeen"] ?? []]
        guard let web = JSON.decode(ReviewState.self, from: body) else { return }
        var st = reviewState(key)
        st.merge(fromWeb: web)
        reviewStates[key] = st; Store.saveReview(key, st)
    }

    /// Open a file from the diff in the editor. Only paths inside the reviewed repo are accepted.
    func openReviewFile(_ key: String, file: String, line: Int?) {
        guard let repo = reviews[key]?.data.repo, !file.isEmpty else { return }
        let full = Store.resolve(repo + "/" + file)
        guard full.hasPrefix(repo + "/") else { Log.app.error("refused to open a path outside the review repo"); return }
        guard FileManager.default.fileExists(atPath: full) else { return toast("\(file) is not in the working tree (deleted or renamed since)") }
        Editor.open(path: full, line: line)
    }

    /// Review keys matching a repo path given by the CLI ("" = every open review).
    func reviewKeys(matching raw: String) -> [String] {
        reviews.keys.filter { raw.isEmpty || $0 == raw || $0 == Controller.reviewPrefix + raw }.sorted()
    }

    func reviewDocs(_ keys: [String]) -> [ReviewDoc] {
        keys.map { k in
            let st = reviewState(k), d = reviews[k]?.data
            return ReviewDoc(path: d?.repo ?? k, branch: d?.branch ?? "", notes: st.notes, submitted: st.submitted)
        }
    }

    /// Claude answers a comment thread (and may resolve or reopen it). Searches the open reviews, or the saved state of
    /// `repo` when that review is not open. Returns a message or an error.
    func replyToReviewNote(repo raw: String, id: String, text: String, resolve: Bool?) -> [String: Any] {
        guard !id.isEmpty else { return ["error": "id is required"] }
        guard !text.isEmpty || resolve != nil else { return ["error": "text (or resolve) is required"] }
        var keys = reviewKeys(matching: raw)
        if !raw.isEmpty && keys.isEmpty { keys = [Controller.reviewPrefix + raw] }
        for k in keys {
            var st = reviewState(k)
            guard st.reply(to: id, text: text, by: ReviewReply.claude, resolve: resolve, now: Date().timeIntervalSince1970,
                           replyId: String(UUID().uuidString.prefix(8)).lowercased()) else { continue }
            reviewStates[k] = st; Store.saveReview(k, st)
            pushReviewNotes(k)
            let what = text.isEmpty ? "updated" : "replied to"
            let state = resolve == true ? " and resolved it" : resolve == false ? " and reopened it" : ""
            return ["message": "\(what) comment \(id)\(state)"]
        }
        return ["error": "no comment with id \(id) in \(raw.isEmpty ? "the open reviews" : raw). Read the ids with lantern_review_comments."]
    }
}
