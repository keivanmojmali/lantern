import Foundation

/// Plain-text renderings of what the user left in the viewer, as Claude reads them (CLI output and MCP tool results).
/// Pure functions: tests/unit/swift covers them.
enum Format {
    /// Longest single code line quoted back; longer ones are cut with "…".
    static let maxCodeLine = 200
    /// A multi-line comment range quotes at most this many lines.
    static let maxCodeLines = 12

    static let noAnswerBoxes = "no answer boxes in the open document(s). Add a ```answer <id>``` fenced block with your question inside."
    static let noComments = "no comments yet. The user can highlight text in the viewer and add a comment."
    static let noReviewComments = "no review comments yet. The user can click a line number in the diff to comment."
    static let doneState = "user pressed Done"
    static let notDoneState = "user has NOT pressed Done yet (may still be commenting)"
    static let replyHint = "Answer a comment with lantern_review_reply (id, text; resolve: true once it is fixed). The user sees the reply in the thread."

    static func quoted(_ text: String, indent: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { "\(indent)> \($0)" }.joined(separator: "\n")
    }

    static func plural(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }

    // MARK: answers

    static func answersPending(_ items: [AnswerItem]) -> Bool { items.contains { !$0.sent } }

    static func answers(_ items: [AnswerItem]) -> String {
        if items.isEmpty { return noAnswerBoxes }
        var out = ""
        for b in items {
            let state = b.sent ? "sent" : b.text.isEmpty ? "not answered yet" : "draft, not sent yet"
            out += "[\(b.id)] \(b.question)\n  (\(state))\n"
            if !b.text.isEmpty { out += quoted(b.text, indent: "  ") + "\n" }
            out += "\n"
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: highlight comments

    /// Pending until every document that has comments was submitted (and at least one has comments).
    static func commentsPending(_ docs: [CommentDoc]) -> Bool {
        let withNotes = docs.filter { !$0.notes.isEmpty }
        return withNotes.isEmpty || withNotes.contains { !$0.submitted }
    }

    static func comments(_ docs: [CommentDoc]) -> String {
        let withNotes = docs.filter { !$0.notes.isEmpty }
        if withNotes.isEmpty { return noComments }
        var out = ""
        for d in withNotes {
            out += "\(d.path) — \(plural(d.notes.count, "comment")), \(d.submitted ? doneState : notDoneState)\n"
            for (i, n) in d.notes.enumerated() {
                let sec = n.section.isEmpty ? "" : " [§ \(n.section)]"
                out += "\n\(i + 1).\(sec) on: \"\(n.quote)\"\n" + quoted(n.text, indent: "   ") + "\n"
            }
            out += "\n"
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: review comments

    static func reviewsPending(_ docs: [ReviewDoc]) -> Bool {
        let withNotes = docs.filter { !$0.notes.isEmpty }
        return withNotes.isEmpty || withNotes.contains { !$0.submitted }
    }

    /// Which view a comment was left in, so Claude knows what its line numbers count: the working tree, HEAD or the
    /// pushed branch. Comments from older versions name a commit, all changes or uncommitted changes.
    static func viewLabel(_ sha: String) -> String {
        switch sha {
        case ReviewScope.all.rawValue: return "all code (working tree)"
        case ReviewScope.committed.rawValue: return "committed code"
        case ReviewScope.pushed.rawValue: return "pushed code"
        case "ALL": return "all changes"
        case "WIP": return "uncommitted changes"
        default: return "commit \(sha.prefix(7))"
        }
    }

    /// The commented code: one line inline, a range as a block of `|` rows.
    static func code(_ code: String, indent: String) -> String {
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false).map { l -> String in
            l.count > maxCodeLine ? String(l.prefix(maxCodeLine)) + "…" : String(l)
        }
        if lines.count <= 1 {
            let one = (lines.first ?? "").trimmingCharacters(in: .whitespaces)
            return one.isEmpty ? "" : "\(indent)code: \(one)\n"
        }
        let shown = lines.count > maxCodeLines ? Array(lines.prefix(maxCodeLines - 1)) + ["…"] : lines
        return "\(indent)code:\n" + shown.map { "\(indent)| \($0)" }.joined(separator: "\n") + "\n"
    }

    static func replyLine(_ r: ReviewReply, indent: String) -> String {
        let who = r.by == ReviewReply.claude ? "Claude" : "You"
        let lines = r.text.split(separator: "\n", omittingEmptySubsequences: false)
        let first = "\(indent)↳ \(who): \(lines.first ?? "")"
        return ([first] + lines.dropFirst().map { "\(indent)  \($0)" }).joined(separator: "\n")
    }

    static func reviews(_ docs: [ReviewDoc]) -> String {
        let withNotes = docs.filter { !$0.notes.isEmpty }
        if withNotes.isEmpty { return noReviewComments }
        var out = ""
        for d in withNotes {
            let open = d.notes.filter { !$0.isResolved }, resolved = d.notes.filter(\.isResolved)
            let counts = resolved.isEmpty ? plural(d.notes.count, "comment") : "\(plural(d.notes.count, "comment")) (\(open.count) open)"
            out += "\(d.path) (\(d.branch)) — \(counts), \(d.submitted ? doneState : notDoneState)\n"
            for (i, n) in open.enumerated() {
                let side = n.side == "old" ? " (removed line)" : ""
                out += "\n\(i + 1). [id \(n.id)] in \(viewLabel(n.sha))\n"
                out += "   \(n.file):\(n.lineLabel)\(side)\n"
                out += code(n.code, indent: "   ")
                out += quoted(n.text, indent: "   ") + "\n"
                for r in n.thread { out += replyLine(r, indent: "   ") + "\n" }
            }
            if !resolved.isEmpty {
                out += "\nResolved (\(resolved.count)):\n"
                for n in resolved {
                    let first = n.text.split(separator: "\n").first.map(String.init) ?? ""
                    out += "- [id \(n.id)] \(n.file):\(n.lineLabel) — \(first)\n"
                }
            }
            out += "\n"
        }
        return (out + replyHint).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
