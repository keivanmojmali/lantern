import Foundation

// The sidecar models. They are stored under the Lantern data folder, never inside the user's .md or repo.

/// What the user typed into an ```answer``` box in the viewer.
struct Answer: Codable, Equatable { var text: String; var sent: Bool; var ts: Double }

/// One ```answer <id>``` fence found in a document: its id and the question written inside it.
struct AnswerBox: Equatable { var id: String; var label: String }

/// A comment the user attached to highlighted text. `quote` is the rendered text they selected, `before` the text just
/// ahead of it (it tells repeats apart), `section` the heading it sits under.
struct Note: Codable, Equatable { var id: String; var quote: String; var before: String; var section: String; var text: String; var ts: Double }

/// All highlight comments on one document. `submitted` means the user pressed Done.
struct NoteSet: Codable, Equatable {
    var notes: [Note] = []
    var submitted = false
}

/// One message in a review comment's thread, after the opening comment.
struct ReviewReply: Codable, Equatable {
    static let claude = "claude"
    static let user = "you"
    var id: String
    var by: String        // ReviewReply.claude or ReviewReply.user
    var text: String
    var ts: Double
}

/// What a git review diffs: all code (the working tree, untracked files included), committed code (HEAD) or pushed code
/// (the branch on the remote), each against where the branch left its base.
enum ReviewScope: String, CaseIterable {
    case all, committed, pushed
    static let fallback = ReviewScope.all
}

/// A comment the user left on a diff line (or a range of lines) in a git review.
/// `sha` names the view it was written in: a `ReviewScope` raw value. Older versions wrote a commit sha, or ALL / WIP. `side` is "new" (an added or context line,
/// `line` is the new-file line) or "old" (a removed line, `line` is the old-file line). A range runs from
/// `startLine`/`startSide` to `line`/`side`; `code` holds the commented lines as they were when the comment was written.
/// The optional fields were added later, so files written by older versions still decode.
struct ReviewNote: Codable, Equatable {
    var id: String
    var sha: String
    var file: String
    var line: Int
    var side: String
    var code: String
    var text: String
    var ts: Double
    var startLine: Int?
    var startSide: String?
    var resolved: Bool?
    var replies: [ReviewReply]?

    var isResolved: Bool { resolved ?? false }
    var thread: [ReviewReply] { replies ?? [] }
    /// "12" or "12-15" (a range on one side; a range spanning both sides keeps the end line only).
    var lineLabel: String {
        guard let s = startLine, s != line, (startSide ?? side) == side else { return String(line) }
        return "\(min(s, line))-\(max(s, line))"
    }
}

/// Everything the user did in one repo's review: comments, files marked viewed, and whether they pressed Done.
/// Files written by older versions also hold `seen` (viewed commits); decoding ignores it.
struct ReviewState: Codable, Equatable {
    var notes: [ReviewNote] = []
    var submitted = false
    var filesSeen: [String]?         // per-file "Viewed" ticks, keyed by the web's file key (path + content hash)

    /// Add a reply to note `id`. `resolve` sets or clears the resolved flag (nil leaves it). A reply from Claude reopens the
    /// round (submitted = false) so the next `--wait` blocks until the user presses Done again. False when no such note.
    @discardableResult
    mutating func reply(to id: String, text: String, by: String, resolve: Bool?, now: Double, replyId: String) -> Bool {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return false }
        if !text.isEmpty { notes[i].replies = notes[i].thread + [ReviewReply(id: replyId, by: by, text: text, ts: now)] }
        if let r = resolve { notes[i].resolved = r }
        if by == ReviewReply.claude { submitted = false }
        return true
    }

    /// Take the state the web view sent, keeping replies it has not seen yet. The web owns the notes list, their text,
    /// resolved flags, viewed marks and Done; replies are unioned by id because Claude can add one while the user is typing.
    mutating func merge(fromWeb web: ReviewState) {
        let mine = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        notes = web.notes.map { n in
            guard let old = mine[n.id], !old.thread.isEmpty else { return n }
            var out = n
            let known = Set(n.thread.map(\.id))
            let merged = n.thread + old.thread.filter { !known.contains($0.id) }
            out.replies = merged.sorted { $0.ts < $1.ts }
            return out
        }
        filesSeen = web.filesSeen
        submitted = web.submitted && !notes.isEmpty
    }
}
