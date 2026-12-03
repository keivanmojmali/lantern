import Foundation
import os

/// Developer-facing logs (read them with Console.app or `log stream --predicate 'subsystem == "<bundle id>"'`).
/// Messages are fixed text with the context interpolated as fields; user content (plan text, comments, code) is never logged.
enum Log {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "lantern"
    static let app = Logger(subsystem: subsystem, category: "app")
    static let store = Logger(subsystem: subsystem, category: "store")
    static let ipc = Logger(subsystem: subsystem, category: "ipc")
    static let git = Logger(subsystem: subsystem, category: "git")
    static let web = Logger(subsystem: subsystem, category: "web")
}
