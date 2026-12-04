import Foundation

// lantern: control the Lantern viewer from the terminal, or run as its MCP server (`lantern mcp`).

let usage = """
lantern — live plan viewer for your terminal workflow

  lantern <file.md|dir>...          open plans (same as `lantern open`)
  lantern open <file|dir>... [--focus]
  lantern close [file|repo]         close one tab, or the whole viewer when nothing is given
  lantern switch <file|index|name>  show another open tab
  lantern window [--width N] [--height N] [--x N] [--y N] [--center] [--minimize|--restore|--fullscreen]
                 [--zoom in|out|reset|125%] [--theme <id>]
                                    resize / move / zoom / recolor Lantern's own window (x,y from top-left of the screen)
  lantern goto <target> [--file F] [--focus]
                                    scroll the viewer to a heading, text snippet or answer-box id
                                    (in a review: a file path, or part of one)
  lantern answers [file] [--wait N] print what the user typed into the document's answer boxes
                                    (--wait N: block up to N seconds until every box is sent)
  lantern comments [file] [--wait N] print the comments the user attached to highlighted text
                                    (--wait N: block up to N seconds until the user presses Done)
  lantern review [dir] [--base REF] [--scope all|committed|pushed] [--file F] [--focus]
                                    review the branch's changes: a file tree on the left, the diffs on the right
                                    (all: everything since the default branch, uncommitted and untracked files
                                    included; committed: up to HEAD; pushed: what is on the remote. Default: all)
  lantern review-comments [dir] [--wait N]
                                    print the comments the user left on diff lines, with ids and threads
                                    (--wait N: block until they press Done)
  lantern review-reply <id> [text...] [--resolve|--reopen] [--repo DIR]
                                    answer a review comment; it shows in the comment's thread
  lantern list                      list open tabs
  lantern snapshot <out.png>        save a PNG of the viewer
  lantern mcp                       run as an MCP server over stdio (lets Claude control the viewer)
"""

func die(_ m: String, _ code: Int32 = 1) -> Never { FileHandle.standardError.write(Data((m + "\n").utf8)); exit(code) }

/// Print the reply's message (or `field`), or exit 1 with its error.
func finish(_ r: [String: Any], field: String = "message", _ fallback: String = "ok") {
    if let e = r["error"] as? String { die(e) }
    print(r[field] as? String ?? fallback)
}

func finish(_ r: Result<String, CLIError>) {
    switch r { case .success(let s): print(s); case .failure(let e): die(e.message) }
}

var args = Array(CommandLine.arguments.dropFirst())
guard let first = args.first else { print(usage); exit(0) }
let known: Set<String> = ["goto", "answers", "comments", "mcp", "review", "review-comments", "review-reply", "open", "close", "switch",
                          "window", "list", "snapshot", "eval", "help", "--help", "-h"]
var cmd = "open"
if known.contains(first) { cmd = first; args.removeFirst() }

func flag(_ n: String) -> Bool { if let i = args.firstIndex(of: n) { args.remove(at: i); return true }; return false }
func opt(_ n: String) -> String? {
    guard let i = args.firstIndex(of: n), i + 1 < args.count else { return nil }
    let v = args[i + 1]; args.removeSubrange(i...(i + 1)); return v
}
func waitOpt() -> Double { opt("--wait").flatMap { Double($0) } ?? 0 }
func pathArg() -> String { args.first.map { Store.resolve($0) } ?? "" }

switch cmd {
case "mcp": MCP.run()
case "help", "--help", "-h": print(usage)

case "open":
    let focus = flag("--focus")
    if args.isEmpty { die("usage: lantern open <file|dir>...") }
    finish(Client.request(["cmd": "open", "paths": args.map { Store.resolve($0) }, "focus": focus]))

case "close":
    finish(Client.request(["cmd": "close", "path": pathArg()], launch: false), "closed")

case "switch":
    guard let t = args.first else { die("usage: lantern switch <file|index|name>") }
    finish(Client.request(["cmd": "switch", "target": FileManager.default.fileExists(atPath: t) ? Store.resolve(t) : t], launch: false))

case "window":
    var req: [String: Any] = ["cmd": "window"]
    for k in ["width", "height", "x", "y"] {
        if let v = opt("--" + k) { guard let n = Int(v) else { die("--\(k) needs a number") }; req[k] = n }
    }
    if let z = opt("--zoom") { req["zoom"] = z }
    if let t = opt("--theme") { req["theme"] = t }
    if flag("--center") { req["center"] = true }
    for s in ["minimize", "restore", "fullscreen"] where flag("--" + s) { req["state"] = s }
    finish(Client.request(req, launch: false))

case "goto":
    let focus = flag("--focus"), file = opt("--file").map { Store.resolve($0) } ?? ""
    guard !args.isEmpty else { die("usage: lantern goto <heading|text|answer-id> [--file F] [--focus]") }
    finish(Client.request(["cmd": "goto", "target": args.joined(separator: " "), "path": file, "focus": focus], launch: false, timeout: 20))

case "review":
    var req: [String: Any] = ["cmd": "review", "focus": flag("--focus")]
    for k in ["base", "scope", "file"] { if let v = opt("--" + k) { req[k] = v } }
    req["repo"] = Store.resolve(args.first ?? ".")
    finish(Client.request(req, timeout: 30))

case "review-comments":
    let wait = waitOpt()
    finish(Client.reviewComments(path: pathArg(), wait: wait))

case "review-reply":
    let resolve: Bool? = flag("--resolve") ? true : flag("--reopen") ? false : nil
    let repo = opt("--repo").map { Store.resolve($0) } ?? ""
    guard let id = args.first else { die("usage: lantern review-reply <id> [text...] [--resolve|--reopen] [--repo DIR]") }
    var req: [String: Any] = ["cmd": "reviewreply", "id": id, "text": args.dropFirst().joined(separator: " "), "path": repo]
    if let r = resolve { req["resolve"] = r }
    finish(Client.request(req, launch: false))

case "answers":
    let wait = waitOpt()
    finish(Client.answers(path: pathArg(), wait: wait))

case "comments":
    let wait = waitOpt()
    finish(Client.comments(path: pathArg(), wait: wait))

case "list":
    let r = Client.request(["cmd": "list"], launch: false)
    if let e = r["error"] as? String { die(e) }
    for p in (r["plans"] as? [[String: Any]] ?? []) {
        print("\(p["active"] as? Bool == true ? "*" : " ") \(p["path"] as? String ?? "")")
    }

case "snapshot":
    guard let out = args.first else { die("usage: lantern snapshot <out.png>") }
    finish(Client.request(["cmd": "snapshot", "out": Store.resolve(out)], launch: false, timeout: 30), "saved")

case "eval":
    guard let js = args.first else { die("usage: lantern eval <js>") }
    finish(Client.request(["cmd": "eval", "js": js], launch: false, timeout: 30), field: "result", "")

default: print(usage)
}
