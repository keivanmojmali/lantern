import Foundation

/// The only place Lantern reads environment variables. Everything else asks `Env`, so the full list of knobs lives here.
enum Env {
    private static var vars: [String: String] { ProcessInfo.processInfo.environment }

    /// Moves the socket, settings and sidecar data (the tests point it at a temp dir).
    static var home: String? { vars["LANTERN_HOME"] }
    /// Test mode: invisible window off every display (`TestWindow`), accessory app, `eval` allowed, never terminates on close.
    static var isTest: Bool { vars["LANTERN_TEST"] != nil }
    /// Which Lantern.app the CLI launches when the app isn't running.
    static var appPath: String? { vars["LANTERN_APP"] }

    /// Variables the CLI passes on when it launches the app, so a test CLI always drives a test app.
    static var forwarded: [String: String] { vars.filter { ["LANTERN_HOME", "LANTERN_TEST"].contains($0.key) } }
}

/// Where Lantern keeps its state. Nothing is ever written next to the user's files.
enum LPaths {
    static var home: String { Env.home ?? (NSHomeDirectory() + "/.lantern") }
    static var socket: String { home + "/lantern.sock" }
    static var settingsDB: String { home + "/settings.db" }
}
