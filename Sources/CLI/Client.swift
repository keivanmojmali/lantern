import Foundation
import Darwin

struct CLIError: Error { let message: String }

/// Talks to the running app over the socket, launching it first when needed.
enum Client {
    /// After launching the app, try to connect this many times, this far apart (10s in all).
    static let connectAttempts = 100
    static let connectInterval: useconds_t = 100_000
    static let defaultTimeout: Double = 15
    /// `--wait` / wait_seconds poll the app this often, and never longer than `maxWait` in all.
    static let pollInterval: UInt32 = 1
    static let maxWait: Double = 300
    static let appName = "Lantern.app"

    static func connect() -> Int32? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        guard IPC.withAddress(LPaths.socket, { Darwin.connect(fd, $0, $1) }) == 0 else { close(fd); return nil }
        return fd
    }

    /// Start Lantern.app in the background. Returns an error message when there is no app to start.
    static func launchApp() -> String? {
        let candidates = [Env.appPath, "/Applications/" + appName, NSHomeDirectory() + "/Applications/" + appName].compactMap { $0 }
        guard let app = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            return "\(appName) not found (run scripts/install.sh, or set LANTERN_APP)"
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        var args = ["-g"]                          // don't steal focus from the terminal
        if Env.isTest { args.append("-n") }        // tests: a new instance, never poke the user's running Lantern
        for (k, v) in Env.forwarded { args += ["--env", "\(k)=\(v)"] }
        p.arguments = args + [app]
        do { try p.run() } catch { return "cannot launch \(appName): \(error.localizedDescription)" }
        p.waitUntilExit()
        return nil
    }

    /// Send one request and wait for the reply. Failures come back as `["error": message]`, never as a crash.
    static func request(_ obj: [String: Any], launch: Bool = true, timeout: Double = defaultTimeout) -> [String: Any] {
        var fd = connect()
        if fd == nil && launch {
            if let e = launchApp() { return ["error": e] }
            for _ in 0..<connectAttempts { usleep(connectInterval); fd = connect(); if fd != nil { break } }
        }
        guard let s = fd else {
            return ["error": launch ? "Lantern is not running and could not be launched (is \(appName) installed? run scripts/install.sh)" : "Lantern is not running"]
        }
        defer { close(s) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        IPC.writeLine(s, obj)
        guard let line = IPC.readLine(s) else { return ["error": "no reply from Lantern (timed out after \(Int(timeout))s)"] }
        return JSON.object(line) ?? ["error": "unreadable reply from Lantern"]
    }

    /// Send `cmd` and decode `field` of the reply as `T`.
    static func fetch<T: Decodable>(_ req: [String: Any], field: String, as type: T.Type) -> Result<T, CLIError> {
        let r = request(req, launch: false)
        if let e = r["error"] as? String { return .failure(CLIError(message: e)) }
        guard let v = JSON.decode(T.self, from: r[field]) else { return .failure(CLIError(message: "unexpected reply from Lantern")) }
        return .success(v)
    }

    /// Fetch, and while `pending` holds and `wait` seconds have not passed, fetch again.
    static func poll<T>(wait: Double, _ fetch: () -> Result<T, CLIError>, pending: (T) -> Bool) -> Result<T, CLIError> {
        let deadline = Date().addingTimeInterval(min(max(wait, 0), maxWait))
        while true {
            let r = fetch()
            guard case .success(let v) = r, pending(v), Date() < deadline else { return r }
            sleep(pollInterval)
        }
    }

    // MARK: what Claude reads back

    static func answers(path: String, wait: Double) -> Result<String, CLIError> {
        poll(wait: wait, { fetch(["cmd": "answers", "path": path], field: "answers", as: [AnswerItem].self) },
             pending: { !$0.isEmpty && Format.answersPending($0) }).map(Format.answers)
    }

    static func comments(path: String, wait: Double) -> Result<String, CLIError> {
        poll(wait: wait, { fetch(["cmd": "comments", "path": path], field: "comments", as: [CommentDoc].self) },
             pending: Format.commentsPending).map(Format.comments)
    }

    static func reviewComments(path: String, wait: Double) -> Result<String, CLIError> {
        poll(wait: wait, { fetch(["cmd": "reviewcomments", "path": path], field: "reviews", as: [ReviewDoc].self) },
             pending: Format.reviewsPending).map(Format.reviews)
    }
}
