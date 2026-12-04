import Foundation

/// The MCP server: newline-delimited JSON-RPC 2.0 over stdio. Each tool maps onto one socket command.
enum MCP {
    static let serverVersion = "1.1.0"
    static let defaultProtocol = "2025-03-26"
    static let methodNotFound = -32601

    static let instructions = """
    Lantern is a lean markdown viewer that shows your plans live in its own window. It is view-only: the user reads, you keep working.
    - When you write or substantially update a plan/spec/design doc (a .md file), call lantern_open with its absolute path so the user can read it rendered. Opening a folder shows every .md in it as tabs.
    - Edits you make to an open file appear live (changed blocks glow), so do NOT re-open after editing. Just keep writing the file.
    - Use lantern_switch to bring a different open file to the front, lantern_close when the doc is no longer relevant, lantern_list to see what is open.
    - Use lantern_window to resize, move, center, minimize or restore Lantern's own window if the user asks for more/less room or a different spot, or to zoom its content in or out (zoom), or to change its color theme (theme).
    - To point the user at something, call lantern_goto with a heading, a text snippet or an answer id; the viewer scrolls there and pulses it. Set focus true only when you need their attention right now.
    - To ask the user questions inside the document, put each one in a fenced block: ```answer q1 (newline) your question (newline) ```. The viewer shows it as a text box with a Send button. Open/refresh the doc, lantern_goto the first box, then read replies with lantern_answers (wait_seconds lets you block until they press Send). Answers are never written into the .md.
    - The user can also highlight any text in the viewer and attach a comment (e.g. to decide an open question and move on), then press "Done" in the viewer or tell you they are done. Read those with lantern_comments: it returns each highlighted quote, its section and the comment. Treat the comments as the user's decisions, then update the doc accordingly. Use wait_seconds to block until they press Done.
    - To let the user review your code changes (committed or not, before or after pushing), call lantern_review with the repo path. The viewer shows the branch's most current changes: a tree of changed files on the left, their diffs on the right in unified or split view. It starts on All code (everything since the default branch, uncommitted and untracked files included); the user can switch to Committed or Pushed. The user comments on a line or a range of lines, and it follows your edits live.
    - Read their review comments with lantern_review_comments (wait_seconds blocks until they press Done). Each open comment has an id, the view it was left in, file:line, the code and the thread so far. Fix what they flagged, then answer each comment with lantern_review_reply (say what you changed; resolve: true when it is done). The user sees your reply in the thread and can reopen it. Use lantern_goto with a file path to point them at a file.
    - lantern_screenshot saves a PNG of the viewer if you need to check how something rendered.
    - Do not steal focus: leave focus false unless the user asks to jump to the viewer.
    """

    private static let waitSchema: [String: Any] = ["type": "integer", "minimum": 0, "maximum": Int(Client.maxWait)]

    static let tools: [[String: Any]] = [
        ["name": "lantern_open", "description": "Open markdown file(s) or a folder of .md files in the Lantern viewer. Launches Lantern if it is not running. Files update live as they change.",
         "inputSchema": ["type": "object", "required": ["paths"], "properties": [
            "paths": ["type": "array", "items": ["type": "string"], "description": "Absolute paths to .md files or folders"],
            "focus": ["type": "boolean", "description": "Bring the viewer to the front (default false)"]]]],
        ["name": "lantern_close", "description": "Close one open file or review, or the whole viewer when no path is given.",
         "inputSchema": ["type": "object", "properties": ["path": ["type": "string", "description": "Absolute path of the file (or repo) to close; omit to close the viewer"]]]],
        ["name": "lantern_switch", "description": "Show a different already-open file (tab).",
         "inputSchema": ["type": "object", "required": ["target"], "properties": ["target": ["type": "string", "description": "Absolute path, 1-based tab index, or part of the file name"]]]],
        ["name": "lantern_list", "description": "List the files currently open in Lantern (the active one is marked).",
         "inputSchema": ["type": "object", "properties": [String: Any]()]],
        ["name": "lantern_goto", "description": "Scroll the viewer to a place in a document so the user sees it (also switches to that tab). Use it when you want to point the user at something: a section, a diagram, a question, or in a review a file. The spot pulses briefly.",
         "inputSchema": ["type": "object", "required": ["target"], "properties": [
            "target": ["type": "string", "description": "Heading text (e.g. \"Open questions\"), a snippet of text from the block, an answer-box id; in a review a file path (or part of one)"],
            "path": ["type": "string", "description": "Absolute path of the file; omit for the file currently shown"],
            "focus": ["type": "boolean", "description": "Also bring Lantern to the front (default false). Use true when you need the user's attention now."]]]],
        ["name": "lantern_answers", "description": "Read what the user typed into the answer boxes of the open document(s). Add a box by writing a fenced block ```answer <id>``` in the markdown with your question as the body. Returns each box's question, text, and whether the user pressed Send.",
         "inputSchema": ["type": "object", "properties": [
            "path": ["type": "string", "description": "Absolute path of the file; omit for all open files"],
            "wait_seconds": waitSchema.merging(["description": "Block until every box has been sent, up to this many seconds (default 0 = return immediately)"]) { a, _ in a }]]],
        ["name": "lantern_comments", "description": "Read the comments the user attached to highlighted text in the open document(s): the selected quote, the section it sits under, and their comment. Also says whether the user pressed Done (finished commenting). Comments are never written into the .md.",
         "inputSchema": ["type": "object", "properties": [
            "path": ["type": "string", "description": "Absolute path of the file; omit for all open files"],
            "wait_seconds": waitSchema.merging(["description": "Block until the user presses Done, up to this many seconds (default 0 = return immediately)"]) { a, _ in a }]]],
        ["name": "lantern_review", "description": "Open a git review of the branch's most current changes in Lantern: a tree of the changed files on the left, their diffs on the right (unified or split). Shows all code by default: everything since the branch left the default branch, committed or not, untracked files included. Works before or after pushing and updates live as you edit or commit. The user ticks files off as viewed and comments on lines.",
         "inputSchema": ["type": "object", "properties": [
            "repo": ["type": "string", "description": "Absolute path of the git repo (or any folder in it). Default: the current directory."],
            "base": ["type": "string", "description": "Branch/ref/sha to compare against. Default: merge-base with the repo's default branch (origin/HEAD, main or master)."],
            "scope": ["type": "string", "enum": ["all", "committed", "pushed"], "description": "What to diff: 'all' (default: the working tree, uncommitted and untracked files included), 'committed' (up to HEAD) or 'pushed' (the branch on the remote)."],
            "file": ["type": "string", "description": "File path (or part of it) to scroll to"],
            "focus": ["type": "boolean", "description": "Bring the viewer to the front (default false)"]]]],
        ["name": "lantern_review_comments", "description": "Read the comments the user left on diff lines in an open git review: id, the view it was left in, file:line (or range), the code, their comment and the replies so far. Resolved comments are listed briefly at the end. Also says whether they pressed Done. Comments are never written into the repo.",
         "inputSchema": ["type": "object", "properties": [
            "repo": ["type": "string", "description": "Absolute path of the repo; omit for all open reviews"],
            "wait_seconds": waitSchema.merging(["description": "Block until the user presses Done, up to this many seconds (default 0 = return immediately)"]) { a, _ in a }]]],
        ["name": "lantern_review_reply", "description": "Reply to one review comment (by the id lantern_review_comments shows), e.g. to say what you changed or to ask back. The reply appears in the comment's thread in the viewer. Set resolve true once the comment is addressed (false reopens it). Replying starts a new round: the user presses Done again when they have looked.",
         "inputSchema": ["type": "object", "required": ["id"], "properties": [
            "id": ["type": "string", "description": "The comment id"],
            "text": ["type": "string", "description": "Your reply (markdown-free plain text). May be empty when only resolving."],
            "resolve": ["type": "boolean", "description": "true: mark resolved; false: reopen; omit: leave as is"],
            "repo": ["type": "string", "description": "Absolute path of the repo; omit to search every open review"]]]],
        ["name": "lantern_window", "description": "Resize, move, zoom or recolor Lantern's own window. Omitted fields stay unchanged; returns the resulting size and position.",
         "inputSchema": ["type": "object", "properties": [
            "width": ["type": "integer", "minimum": 320, "description": "Window width in points"],
            "height": ["type": "integer", "minimum": 300, "description": "Window height in points"],
            "x": ["type": "integer", "description": "Left edge, from the left of the main screen"],
            "y": ["type": "integer", "description": "Top edge, from the top of the main screen"],
            "center": ["type": "boolean", "description": "Center the window on screen"],
            "state": ["type": "string", "enum": ["minimize", "restore", "fullscreen"]],
            "zoom": ["type": "string", "description": "Zoom the content: in, out, reset, a percentage (\"125%\") or a factor (\"1.25\")"],
            "theme": ["type": "string", "enum": Theme.all.map(\.id), "description": "Color theme; system follows macOS light/dark. The user can also pick one in View ▸ Theme."]]]],
        ["name": "lantern_screenshot", "description": "Save a PNG screenshot of the viewer and return its path.",
         "inputSchema": ["type": "object", "properties": ["out": ["type": "string", "description": "Output path (default \(IPC.defaultSnapshot))"]]]],
    ]

    private static func path(_ a: [String: Any], _ k: String) -> String { (a[k] as? String).map { Store.resolve($0) } ?? "" }
    private static func wait(_ a: [String: Any]) -> Double { (a["wait_seconds"] as? NSNumber)?.doubleValue ?? 0 }
    private static func text(_ r: Result<String, CLIError>) -> (String, Bool) {
        switch r { case .success(let s): return (s, false); case .failure(let e): return (e.message, true) }
    }
    private static func message(_ r: [String: Any], _ ok: String) -> (String, Bool) {
        if let e = r["error"] as? String { return (e, true) }
        return (r["message"] as? String ?? ok, false)
    }

    /// Run one tool. Returns the text shown to Claude and whether it is an error.
    static func call(_ name: String, _ a: [String: Any]) -> (String, Bool) {
        switch name {
        case "lantern_open":
            guard let paths = a["paths"] as? [String], !paths.isEmpty else { return ("paths is required", true) }
            return message(Client.request(["cmd": "open", "paths": paths.map { Store.resolve($0) }, "focus": a["focus"] as? Bool ?? false]), "opened")
        case "lantern_close":
            return message(Client.request(["cmd": "close", "path": path(a, "path")], launch: false), "closed")
        case "lantern_switch":
            guard let t = a["target"] as? String else { return ("target is required", true) }
            return message(Client.request(["cmd": "switch", "target": FileManager.default.fileExists(atPath: t) ? Store.resolve(t) : t], launch: false), "ok")
        case "lantern_list":
            let r = Client.request(["cmd": "list"], launch: false)
            if let e = r["error"] as? String { return (e, true) }
            let ps = r["plans"] as? [[String: Any]] ?? []
            return (ps.isEmpty ? "nothing open" : ps.map { "\($0["active"] as? Bool == true ? "* " : "  ")\($0["path"] as? String ?? "")" }.joined(separator: "\n"), false)
        case "lantern_goto":
            guard let t = a["target"] as? String, !t.isEmpty else { return ("target is required", true) }
            return message(Client.request(["cmd": "goto", "target": t, "path": path(a, "path"), "focus": a["focus"] as? Bool ?? false], launch: false, timeout: 20), "ok")
        case "lantern_answers": return text(Client.answers(path: path(a, "path"), wait: wait(a)))
        case "lantern_comments": return text(Client.comments(path: path(a, "path"), wait: wait(a)))
        case "lantern_review":
            var req: [String: Any] = ["cmd": "review", "repo": Store.resolve(a["repo"] as? String ?? "."), "focus": a["focus"] as? Bool ?? false]
            for k in ["base", "scope", "file"] { if let v = a[k] as? String, !v.isEmpty { req[k] = v } }
            return message(Client.request(req, timeout: 30), "opened")
        case "lantern_review_comments": return text(Client.reviewComments(path: path(a, "repo"), wait: wait(a)))
        case "lantern_review_reply":
            guard let id = a["id"] as? String, !id.isEmpty else { return ("id is required", true) }
            var req: [String: Any] = ["cmd": "reviewreply", "id": id, "text": a["text"] as? String ?? "", "path": path(a, "repo")]
            if let r = a["resolve"] as? Bool { req["resolve"] = r }
            return message(Client.request(req, launch: false), "replied")
        case "lantern_window":
            var req: [String: Any] = ["cmd": "window"]
            for k in ["width", "height", "x", "y", "center", "state", "zoom", "theme"] { if let v = a[k] { req[k] = v } }
            return message(Client.request(req, launch: false), "ok")
        case "lantern_screenshot":
            let out = (a["out"] as? String).map { Store.resolve($0) } ?? IPC.defaultSnapshot
            let r = Client.request(["cmd": "snapshot", "out": out], launch: false, timeout: 30)
            if let e = r["error"] as? String { return (e, true) }
            return ("saved \(out)", false)
        default: return ("unknown tool \(name)", true)
        }
    }

    static func run() -> Never {
        func send(_ o: [String: Any]) {
            guard let d = JSON.data(o), let s = String(data: d, encoding: .utf8) else { return }
            print(s); fflush(stdout)
        }
        while let line = readLine() {
            guard let d = line.data(using: .utf8), let m = JSON.object(d) else { continue }
            let method = m["method"] as? String ?? ""
            guard let rid = m["id"] else { continue }   // notifications (e.g. notifications/initialized) get no reply
            switch method {
            case "initialize":
                let want = (m["params"] as? [String: Any])?["protocolVersion"] as? String ?? defaultProtocol
                send(["jsonrpc": "2.0", "id": rid, "result": ["protocolVersion": want, "capabilities": ["tools": [String: Any]()],
                                                              "serverInfo": ["name": "lantern", "version": serverVersion], "instructions": instructions]])
            case "ping": send(["jsonrpc": "2.0", "id": rid, "result": [String: Any]()])
            case "tools/list": send(["jsonrpc": "2.0", "id": rid, "result": ["tools": tools]])
            case "tools/call":
                let p = m["params"] as? [String: Any] ?? [:]
                let (text, isErr) = call(p["name"] as? String ?? "", p["arguments"] as? [String: Any] ?? [:])
                send(["jsonrpc": "2.0", "id": rid, "result": ["content": [["type": "text", "text": text]], "isError": isErr]])
            default: send(["jsonrpc": "2.0", "id": rid, "error": ["code": methodNotFound, "message": "method not found: \(method)"]])
            }
        }
        exit(0)
    }
}
