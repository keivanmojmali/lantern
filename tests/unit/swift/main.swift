import Foundation

// Unit tests for the pure Swift parts: the review models, the text Claude reads back (Format), git status parsing and
// each review scope on a throwaway repo. No app, no window, no socket. scripts/unit.sh compiles this with Sources/Shared,
// Sources/App/Git.swift and Sources/CLI/Format.swift and runs it.

var failures = 0, passed = 0
func check(_ ok: Bool, _ what: String, file: StaticString = #file, line: UInt = #line) {
    if ok { passed += 1 } else { failures += 1; print("FAIL \(what) (line \(line))") }
}
func eq<T: Equatable>(_ a: T, _ b: T, _ what: String, line: UInt = #line) {
    check(a == b, "\(what): got \(a), want \(b)", line: line)
}

// Everything the code under test writes goes to a fresh per-user temp folder, never to the real ~/.lantern. It must sit
// outside any git repo, so the "not a git repository" case is real.
let scratch = NSTemporaryDirectory() + "lantern-unit-" + String(ProcessInfo.processInfo.processIdentifier)
try? FileManager.default.removeItem(atPath: scratch)
do { try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true) } catch { print("cannot create \(scratch)"); exit(1) }
setenv("LANTERN_HOME", scratch + "/home", 1)

func note(_ id: String, text: String = "why?", replies: [ReviewReply]? = nil, resolved: Bool? = nil) -> ReviewNote {
    ReviewNote(id: id, sha: ReviewScope.all.rawValue, file: "src/a.ts", line: 3, side: "new", code: "const x = 1;", text: text, ts: 100,
               startLine: nil, startSide: nil, resolved: resolved, replies: replies)
}

// MARK: ReviewNote

do {
    var n = note("n1")
    eq(n.lineLabel, "3", "single line label")
    n.startLine = 7; n.startSide = "new"
    eq(n.lineLabel, "3-7", "range label is low-high")
    n.startSide = "old"
    eq(n.lineLabel, "3", "range across sides keeps the end line")
    eq(note("n2").isResolved, false, "resolved defaults to false")
    eq(note("n3").thread, [], "thread defaults to empty")
}

// Files written before ranges, threads, resolve and scopes existed (with the old per-commit "seen" list) still decode.
do {
    let old = #"{"notes":[{"id":"a","sha":"WIP","file":"x.swift","line":1,"side":"new","code":"let a","text":"t","ts":1}],"seen":["WIP"],"submitted":true}"#
    let st = try? JSONDecoder().decode(ReviewState.self, from: Data(old.utf8))
    check(st != nil, "old review state decodes")
    eq(st?.notes.first?.thread ?? [ReviewReply(id: "x", by: "", text: "", ts: 0)], [], "old note has no replies")
    check(st?.filesSeen == nil, "old state has no filesSeen")
    eq(st?.submitted ?? false, true, "old submitted flag kept")
}

// MARK: ReviewState.reply

do {
    var st = ReviewState(notes: [note("n1")], submitted: true, filesSeen: nil)
    check(st.reply(to: "n1", text: "Because.", by: ReviewReply.claude, resolve: nil, now: 200, replyId: "r1"), "reply finds the note")
    eq(st.notes[0].thread.map(\.text), ["Because."], "reply appended")
    eq(st.submitted, false, "a reply from Claude reopens the round")
    check(!st.reply(to: "nope", text: "x", by: ReviewReply.claude, resolve: nil, now: 0, replyId: "r2"), "unknown id is refused")
    st.reply(to: "n1", text: "", by: ReviewReply.claude, resolve: true, now: 300, replyId: "r3")
    eq(st.notes[0].isResolved, true, "resolve without text")
    eq(st.notes[0].thread.count, 1, "empty text adds no reply")
    st.submitted = true
    st.reply(to: "n1", text: "ok", by: ReviewReply.user, resolve: false, now: 400, replyId: "r4")
    eq(st.submitted, true, "a reply from the user does not reopen the round")
    eq(st.notes[0].isResolved, false, "reopen")
}

// MARK: ReviewState.merge

do {
    let claude = ReviewReply(id: "c1", by: ReviewReply.claude, text: "fixed", ts: 50)
    let mine = ReviewReply(id: "y1", by: ReviewReply.user, text: "thanks", ts: 60)
    var native = ReviewState(notes: [note("n1", replies: [claude]), note("gone")], submitted: false, filesSeen: nil)
    let web = ReviewState(notes: [note("n1", text: "edited", replies: [mine], resolved: true)], submitted: true, filesSeen: ["k"])
    native.merge(fromWeb: web)
    eq(native.notes.map(\.id), ["n1"], "the web owns the note list (deletes win)")
    eq(native.notes[0].text, "edited", "the web owns the text")
    eq(native.notes[0].isResolved, true, "the web owns resolved")
    eq(native.notes[0].thread.map(\.id), ["c1", "y1"], "replies unioned by id, in time order")
    eq(native.filesSeen ?? [], ["k"], "filesSeen from the web")
    eq(native.submitted, true, "submitted from the web")

    var empty = ReviewState()
    empty.merge(fromWeb: ReviewState(notes: [], submitted: true, filesSeen: nil))
    eq(empty.submitted, false, "Done with no comments is not submitted")
}

// MARK: Store round trip

do {
    var st = ReviewState(notes: [note("n1")], submitted: false, filesSeen: ["f"])
    st.reply(to: "n1", text: "hi", by: ReviewReply.claude, resolve: nil, now: 1, replyId: "r")
    Store.saveReview("git:/repo", st)
    eq(Store.loadReview("git:/repo"), st, "review state saved and loaded")
    eq(Store.loadReview("git:/other"), ReviewState(), "missing file loads empty")
    eq(Store.answerBoxes("x\n```answer q1\nWhy?\n```\n").map(\.id), ["q1"], "answer fences found")
}

// MARK: Format

do {
    eq(Format.viewLabel("all"), "all code (working tree)", "all label")
    eq(Format.viewLabel("committed"), "committed code", "committed label")
    eq(Format.viewLabel("pushed"), "pushed code", "pushed label")
    eq(Format.viewLabel("ALL"), "all changes", "older ALL label")
    eq(Format.viewLabel("WIP"), "uncommitted changes", "older WIP label")
    eq(Format.viewLabel("abc1234def"), "commit abc1234", "older commit label")
    eq(ReviewScope.allCases.map(\.rawValue), ["all", "committed", "pushed"], "scope names the CLI, MCP and web share")
    eq(ReviewScope(rawValue: "nope"), nil, "unknown scope refused")

    eq(Format.code("  let a = 1  ", indent: ""), "code: let a = 1\n", "one line inline")
    eq(Format.code("", indent: ""), "", "no code, no line")
    let many = (1...20).map { "l\($0)" }.joined(separator: "\n")
    let block = Format.code(many, indent: "")
    eq(block.split(separator: "\n").count, Format.maxCodeLines + 1, "long range capped")
    check(Format.code(String(repeating: "x", count: 500), indent: "").hasSuffix("…\n"), "long line cut")

    var n = note("n1", replies: [ReviewReply(id: "r", by: ReviewReply.claude, text: "Because 2.", ts: 1)])
    n.text = "Why 2?"
    let doc = ReviewDoc(path: "/repo", branch: "feat", notes: [n, note("n2", text: "old one", resolved: true)], submitted: false)
    let out = Format.reviews([doc])
    check(out.contains("2 comments (1 open)"), "counts open comments")
    check(out.contains(Format.notDoneState), "says Done not pressed")
    check(out.contains("[id n1] in all code (working tree)"), "id and view")
    check(out.contains("src/a.ts:3"), "file and line")
    check(out.contains("code: const x = 1;"), "code")
    check(out.contains("> Why 2?"), "comment quoted")
    check(out.contains("↳ Claude: Because 2."), "thread shown")
    check(out.contains("Resolved (1):\n- [id n2] src/a.ts:3 — old one"), "resolved listed apart")
    check(out.hasSuffix(Format.replyHint), "ends with the reply hint")
    eq(Format.reviews([]), Format.noReviewComments, "no comments message")

    check(Format.reviewsPending([]), "pending with no comments")
    check(Format.reviewsPending([doc]), "pending until Done")
    var done = doc; done.submitted = true
    check(!Format.reviewsPending([done]), "not pending after Done")

    let items = [AnswerItem(path: "/p.md", id: "q1", question: "Name?", text: "Lantern", sent: true),
                 AnswerItem(path: "/p.md", id: "q2", question: "Color?", text: "", sent: false)]
    eq(Format.answers(items), "[q1] Name?\n  (sent)\n  > Lantern\n\n[q2] Color?\n  (not answered yet)", "answers text")
    check(Format.answersPending(items), "answers pending while a box is unsent")
    eq(Format.answers([]), Format.noAnswerBoxes, "no answer boxes message")

    let cd = CommentDoc(path: "/p.md", notes: [Note(id: "c", quote: "the plan", before: "", section: "Goal", text: "shorter", ts: 1)], submitted: true)
    eq(Format.comments([cd]), "/p.md — 1 comment, \(Format.doneState)\n\n1. [§ Goal] on: \"the plan\"\n   > shorter", "comments text")
    check(!Format.commentsPending([cd]), "comments not pending after Done")
}

// MARK: Zoom

do {
    eq(Zoom.step(1, by: 1), 1.1, "zoom in from 100%")
    eq(Zoom.step(1, by: -1), 0.9, "zoom out from 100%")
    eq(Zoom.step(0.67, by: 1), 0.75, "a step's neighbour, not itself")
    eq(Zoom.step(1.2, by: 1), 1.25, "between steps: up to the next")
    eq(Zoom.step(1.2, by: -1), 1.1, "between steps: down to the previous")
    eq(Zoom.step(Zoom.maximum, by: 1), Zoom.maximum, "stays at the top")
    eq(Zoom.step(Zoom.minimum, by: -1), Zoom.minimum, "stays at the bottom")
    eq(Zoom.resolve("in", from: 1), 1.1, "in")
    eq(Zoom.resolve("OUT", from: 1), 0.9, "out, any case")
    eq(Zoom.resolve("reset", from: 2), 1, "reset")
    eq(Zoom.resolve("125%", from: 1), 1.25, "percentage")
    eq(Zoom.resolve("150", from: 1), 1.5, "bare percentage")
    eq(Zoom.resolve("1.75", from: 1), 1.75, "factor")
    eq(Zoom.resolve("900%", from: 1), Zoom.maximum, "clamped high")
    eq(Zoom.resolve("10%", from: 1), Zoom.minimum, "clamped low")
    eq(Zoom.resolve("big", from: 1), nil, "nonsense refused")
    eq(Zoom.resolve("0", from: 1), nil, "zero refused")
    eq(Zoom.parse(""), 1, "empty setting is 100%")
    eq(Zoom.parse("1.25"), 1.25, "saved level")
    eq(Zoom.parse("40"), Zoom.maximum, "saved level clamped")
    eq(Zoom.label(0.67), "67%", "label rounds")
    eq(SettingsDB.defaults[.zoom], "1", "zoom defaults to 100%")
    check(SettingsDB.webWritable[.zoom] == nil, "the page cannot set the zoom")
}

// MARK: TestWindow
do {
    let size = CGSize(width: 1000, height: 780)
    let one = [CGRect(x: 0, y: 0, width: 1512, height: 982)]
    let o1 = TestWindow.origin(screens: one, size: size)
    check(TestWindow.isOffScreen(CGRect(origin: o1, size: size), screens: one), "test window off a single display")
    // a display placed far to the left, where a fixed x of -4000 would land
    let wide = one + [CGRect(x: -5120, y: -400, width: 5120, height: 2160)]
    check(!TestWindow.isOffScreen(CGRect(x: -4000, y: 100, width: 1000, height: 780), screens: wide), "fixed -4000 is on a left display")
    let o2 = TestWindow.origin(screens: wide, size: size)
    check(TestWindow.isOffScreen(CGRect(origin: o2, size: size), screens: wide), "test window off every display")
    check(o2.x == -5120 - 1000 - TestWindow.margin, "parked past the leftmost display")
    check(TestWindow.isOffScreen(CGRect(origin: TestWindow.origin(screens: [], size: size), size: size), screens: []), "no displays: still a point")
}

// MARK: Theme

do {
    eq(Set(Theme.all.map(\.id)).count, Theme.all.count, "theme ids are unique")
    eq(Theme.saved(SettingsDB.defaults[.theme] ?? ""), Theme.system, "the default theme follows macOS")
    eq(Theme.find("NORD")?.id, "nord", "find by id, any case")
    eq(Theme.find("Solarized Dark")?.id, "solarized-dark", "find by name")
    eq(Theme.find("neon"), nil, "unknown theme")
    eq(Theme.saved("neon"), Theme.system, "an unknown saved theme falls back to system")
    check(Theme.system.web["dark"] == nil, "system leaves light/dark to the page")
    eq(Theme.find("dracula")?.web["dark"] as? Bool, true, "a dark theme says so")
    // the settings drawer's list: every theme, in menu order, each with its name
    eq(Theme.webList.map { $0["id"] as? String ?? "" }, Theme.all.map(\.id), "webList has every theme, in order")
    eq(Theme.webList.first?["name"] as? String, Theme.system.name, "webList carries the names")
    check(Theme.webList.first?["dark"] == nil && Theme.webList.last?["dark"] as? Bool == true, "webList says which are dark")
    check(SettingsDB.webWritable[.theme] == nil, "the page cannot set the theme")
    eq(SettingsDB.webWritable[.wrap], ["on", "off"], "the page may toggle wrapping")
    eq(SettingsDB.defaults[.wrap], "off", "long lines scroll by default")
    // the review layout the user drags: numbers in a range, nothing else
    check(SettingsDB.webAccepts(.diffSplit, "50") && SettingsDB.webAccepts(.diffSplit, "37.5"), "the page may move the split divider")
    check(!SettingsDB.webAccepts(.diffSplit, "95") && !SettingsDB.webAccepts(.diffSplit, "nan") && !SettingsDB.webAccepts(.diffSplit, "wide"), "a split outside 20–80% is refused")
    check(SettingsDB.webAccepts(.reviewTreeWidth, "320") && !SettingsDB.webAccepts(.reviewTreeWidth, "40"), "the tree width has a range")
    check(SettingsDB.webAccepts(.reviewTree, "off") && !SettingsDB.webAccepts(.reviewTree, "320"), "the tree is shown or hidden")
    check(!SettingsDB.webAccepts(.zoom, "1.5") && !SettingsDB.webAccepts(.editor, "x"), "other keys stay native-only")
    check(["diffSplit", "reviewTree", "reviewTreeWidth"].allSatisfy { SettingsDB.shared.webValues[$0] != nil }, "the layout is sent to the page")
    eq(SettingsDB.defaults[.diffSplit], "50", "split view starts with equal halves")
    // every theme but system has a palette in themes.css (run from the repo root, as unit.sh does)
    let css = (try? String(contentsOfFile: "Resources/web/themes.css", encoding: .utf8)) ?? ""
    check(!css.isEmpty, "themes.css is readable")
    for t in Theme.all where t != Theme.system { check(css.contains("[data-palette=\(t.id)] {"), "themes.css has a palette for \(t.id)") }
}

// MARK: Git.statusPaths

do {
    eq(Git.statusPaths("R  new.ts\0old.ts\0 M a.ts\0?? dir/c.txt\0"), ["new.ts", "a.ts", "dir/c.txt"], "a rename keeps the new path, skips the old")
    eq(Git.statusPaths(""), [], "clean tree")
}

// MARK: Git.load / Git.patch on a throwaway repo

do {
    let repo = scratch + "/repo"
    try? FileManager.default.createDirectory(atPath: repo, withIntermediateDirectories: true)
    let id = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false"]
    func write(_ name: String, _ s: String) { FileManager.default.createFile(atPath: repo + "/" + name, contents: Data(s.utf8)) }
    func commit(_ msg: String, _ paths: [String] = ["-A"]) { Git.run(["add"] + paths, in: repo); Git.run(id + ["commit", "-q", "-m", msg], in: repo) }
    Git.run(["init", "-q", "-b", "main"], in: repo)
    write("a.ts", "export const x = 1;\n"); write("w.ts", "  let w = 1;\n"); commit("base")
    Git.run(["checkout", "-q", "-b", "feat/x"], in: repo)
    write("a.ts", "export const x = 2;\n"); commit("bump x")
    write("b.ts", "export const y = 1;\n"); commit("add y")
    write("c.txt", "untracked\n")

    let (d0, err) = Git.load(repo: repo, base: nil)
    check(d0 != nil, "load: \(err)")
    if let d = d0 {
        eq(d.branch, "feat/x", "branch")
        eq(d.baseLabel, "main", "default branch found without a remote")
        eq([d.ahead, d.unpushed, d.wip], [2, 2, 1], "two commits, none pushed, one untracked file")
        eq(d.pushedLabel, "", "never pushed")
        let all = Git.patch(d, scope: .all)
        check(all.error.isEmpty && all.patch.contains("+export const x = 2;") && all.patch.contains("b/b.ts") && all.patch.contains("+untracked"),
              "all code: the commits and untracked files")
        eq(all.untracked, ["c.txt"], "untracked files listed")
        let committed = Git.patch(d, scope: .committed)
        check(committed.patch.contains("b/b.ts") && !committed.patch.contains("c.txt"), "committed: no untracked files")
        let pushed = Git.patch(d, scope: .pushed)
        check(pushed.patch.isEmpty && pushed.error.isEmpty, "pushed: empty, not an error, before the first push")

        write("a.ts", "export const x = 3;\n")
        let sig1 = Git.signature(repo)
        check(sig1 != d.sig, "signature moves with an uncommitted edit")
        if let d1 = Git.load(repo: repo, base: nil).0 {
            eq(d1.wip, 2, "edited file counted")
            check(Git.patch(d1, scope: .all).patch.contains("+export const x = 3;"), "all code shows the uncommitted edit")
            let c = Git.patch(d1, scope: .committed).patch
            check(c.contains("+export const x = 2;") && !c.contains("x = 3"), "committed leaves it out")
        } else { check(false, "reload after edit") }
        write("a.ts", "export const x = 40;\n")
        check(Git.signature(repo) != sig1, "signature moves when an already-modified file changes again")

        write("w.ts", "let w = 1;\n")
        if let d2 = Git.load(repo: repo, base: nil).0 {
            check(Git.patch(d2, scope: .all).patch.contains("b/w.ts"), "whitespace change shown")
            check(!Git.patch(d2, scope: .all, ignoreWhitespace: true).patch.contains("b/w.ts"), "hidden with -w")
        } else { check(false, "reload after reindent") }

        // Push to a bare remote, then commit once more locally: Pushed shows what the remote has, not the local commit.
        let remote = scratch + "/remote.git"
        Git.run(["init", "-q", "--bare", remote], in: scratch)
        Git.run(["remote", "add", "origin", remote], in: repo)
        Git.run(["push", "-q", "origin", "main", "feat/x"], in: repo)
        write("d.ts", "export const z = 1;\n"); commit("local only", ["d.ts"])
        if let d3 = Git.load(repo: repo, base: nil).0 {
            eq(d3.baseLabel, "origin/main", "the remote's default branch is the base")
            eq(d3.pushedLabel, "origin/feat/x", "pushed branch found")
            eq([d3.ahead, d3.unpushed], [3, 1], "three commits, one not pushed")
            let p = Git.patch(d3, scope: .pushed)
            check(p.error.isEmpty && p.patch.contains("b/b.ts") && !p.patch.contains("d.ts") && !p.patch.contains("x = 40"), "pushed: the remote branch only")
            check(Git.patch(d3, scope: .committed).patch.contains("b/d.ts"), "committed includes the local commit")
        } else { check(false, "reload after push") }
    }
    try? FileManager.default.createDirectory(atPath: scratch + "/plain", withIntermediateDirectories: true)
    eq(Git.load(repo: scratch + "/plain", base: nil).1.hasPrefix("not a git repository"), true, "non-repo refused")
    eq(Git.load(repo: repo, base: "no-such-ref").1, "unknown base ref: no-such-ref", "bad base refused")
}

try? FileManager.default.removeItem(atPath: scratch)
print("swift unit: \(passed) passed, \(failures) failed")
exit(failures == 0 ? 0 : 1)
