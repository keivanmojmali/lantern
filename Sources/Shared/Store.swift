import Foundation
import CryptoKit

/// Path normalising, content hashes, and the sidecar files (answers, comments, review state) in the data folder.
enum Store {
    /// One spelling per file: tilde expanded, relative to the cwd, symlinks resolved. The app and the CLI both use it, so keys match.
    static func resolve(_ p: String) -> String {
        let expanded = (p as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
        return url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    /// Short content fingerprint (change detection only, not security).
    static func hash(_ s: String) -> String { hex(s, bytes: 8) }
    /// Sidecar file name for a document path or review key.
    static func key(_ path: String) -> String { hex(path, bytes: 12) }
    private static func hex(_ s: String, bytes: Int) -> String {
        SHA256.hash(data: Data(s.utf8)).prefix(bytes).map { String(format: "%02x", $0) }.joined()
    }

    static var dir: String {
        let f = SettingsDB.shared.get(.dataFolder)
        let base = f.isEmpty ? LPaths.home : (f as NSString).expandingTildeInPath
        let d = base + "/data"
        do { try FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true) } catch {
            Log.store.error("cannot create data folder: \(error.localizedDescription, privacy: .public)")
        }
        return d
    }

    private static let answerFence = "^```answer[ \\t]+(\\S+)[ \\t]*\\n([\\s\\S]*?)^```"

    /// The ```answer <id>``` fences in a document, in order.
    static func answerBoxes(_ content: String) -> [AnswerBox] {
        guard let re = try? NSRegularExpression(pattern: answerFence, options: [.anchorsMatchLines]) else { return [] }
        let ns = content as NSString
        return re.matches(in: content, range: NSRange(location: 0, length: ns.length)).map {
            AnswerBox(id: ns.substring(with: $0.range(at: 1)), label: ns.substring(with: $0.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    static func loadAnswers(_ path: String) -> [String: Answer] { load(file(path, "answers"), default: [:]) }
    static func saveAnswers(_ path: String, _ a: [String: Answer]) { save(file(path, "answers"), a) }
    static func loadNotes(_ path: String) -> NoteSet { load(file(path, "comments"), default: NoteSet()) }
    static func saveNotes(_ path: String, _ n: NoteSet) { save(file(path, "comments"), n) }
    static func loadReview(_ key: String) -> ReviewState { load(file(key, "review"), default: ReviewState()) }
    static func saveReview(_ key: String, _ s: ReviewState) { save(file(key, "review"), s) }

    private static func file(_ path: String, _ kind: String) -> String { dir + "/" + key(path) + "." + kind + ".json" }

    /// A missing file is normal (nothing saved yet). An unreadable one is logged and treated as empty.
    private static func load<T: Decodable>(_ file: String, default empty: T) -> T {
        guard let d = FileManager.default.contents(atPath: file) else { return empty }
        do { return try JSONDecoder().decode(T.self, from: d) } catch {
            Log.store.error("cannot decode sidecar \((file as NSString).lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return empty
        }
    }

    private static func save<T: Encodable>(_ file: String, _ value: T) {
        do { try JSONEncoder().encode(value).write(to: URL(fileURLWithPath: file), options: .atomic) } catch {
            Log.store.error("cannot write sidecar \((file as NSString).lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
