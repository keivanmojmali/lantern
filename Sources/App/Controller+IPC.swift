import AppKit

/// Socket commands from the `lantern` CLI (and so from the MCP tools). Each replies with `message`, `error` or a payload.
extension Controller {
    func handle(_ req: [String: Any], reply: @escaping IPCServer.Reply) {
        let cmd = req["cmd"] as? String ?? ""
        switch cmd {
        case "open":
            open(paths: req["paths"] as? [String] ?? [], focus: req["focus"] as? Bool ?? false) { msg, failed in reply(failed ? ["error": msg] : ["message": msg]) }
        case "close": close(req["path"] as? String ?? "", reply: reply)
        case "switch":
            let t = req["target"] as? String ?? ""
            guard let h = resolvePlan(t) else { return reply(["error": "no such plan: \(t)"]) }
            activate(h); reply(["message": "switched to \((h as NSString).lastPathComponent)"])
        case "goto": goto(req, reply: reply)
        case "answers":
            guard let targets = targets(req["path"] as? String ?? "") else { return reply(["error": "no such plan: \(req["path"] ?? "")"]) }
            let items = targets.flatMap { p -> [AnswerItem] in
                let saved = answers(p)
                return Store.answerBoxes(plans[p]?.content ?? "").map {
                    AnswerItem(path: p, id: $0.id, question: $0.label, text: saved[$0.id]?.text ?? "", sent: saved[$0.id]?.sent ?? false)
                }
            }
            reply(["answers": JSON.value(items)])
        case "comments":
            guard let targets = targets(req["path"] as? String ?? "") else { return reply(["error": "no such plan: \(req["path"] ?? "")"]) }
            let docs = targets.filter { plans[$0] != nil }.map { p -> CommentDoc in let n = notes(p); return CommentDoc(path: p, notes: n.notes, submitted: n.submitted) }
            reply(["comments": JSON.value(docs)])
        case "review":
            var scope: ReviewScope?
            if let raw = nonEmpty(req["scope"]) {
                guard let s = ReviewScope(rawValue: raw.lowercased()) else {
                    return reply(["error": "unknown scope: \(raw) (use \(ReviewScope.allCases.map(\.rawValue).joined(separator: ", ")))"])
                }
                scope = s
            }
            openReview(repo: req["repo"] as? String ?? "", base: nonEmpty(req["base"]), scope: scope,
                       file: req["file"] as? String, focus: req["focus"] as? Bool ?? false, reply: reply)
        case "reviewcomments":
            let raw = req["path"] as? String ?? ""
            let keys = reviewKeys(matching: raw)
            if keys.isEmpty { return reply(["error": raw.isEmpty ? "no review is open. Open one with lantern_review." : "no review open for \(raw)"]) }
            reply(["reviews": JSON.value(reviewDocs(keys))])
        case "reviewreply":
            reply(replyToReviewNote(repo: req["path"] as? String ?? "", id: req["id"] as? String ?? "", text: req["text"] as? String ?? "",
                                    resolve: req["resolve"] as? Bool))
        case "window": reply(windowCmd(req))
        case "list": reply(["plans": order.map { ["path": $0, "active": $0 == activePath] as [String: Any] }])
        case "snapshot": snapshot(to: nonEmpty(req["out"]) ?? IPC.defaultSnapshot, reply: reply)
        case "eval":
            guard Env.isTest else { return reply(["error": "eval is only available with LANTERN_TEST=1"]) }
            web.evaluateJavaScript(req["js"] as? String ?? "") { r, e in
                if let e = e { reply(["error": "\(e)"]) } else { reply(["result": r.map { "\($0)" } ?? ""]) }
            }
        default:
            Log.ipc.error("unknown command: \(cmd, privacy: .public)")
            reply(["error": "unknown command: \(cmd)"])
        }
    }

    private func nonEmpty(_ v: Any?) -> String? { (v as? String).flatMap { $0.isEmpty ? nil : $0 } }

    /// "" means every open tab; otherwise the one tab `t` names (nil when nothing matches).
    private func targets(_ t: String) -> [String]? {
        if t.isEmpty { return order }
        return resolvePlan(t).map { [$0] }
    }

    private func close(_ raw: String, reply: @escaping IPCServer.Reply) {
        guard !raw.isEmpty else {
            reply(["message": "closed"])
            DispatchQueue.main.asyncAfter(deadline: .now() + Tuning.closeAllDelay) { self.closeAll() }
            return
        }
        let p = reviews[Controller.reviewPrefix + raw] != nil ? Controller.reviewPrefix + raw : raw
        guard plans[p] != nil || reviews[p] != nil else { return reply(["error": "not open: \(raw)"]) }
        closePlan(p); reply(["message": "closed \((p as NSString).lastPathComponent)"])
    }

    private func goto(_ req: [String: Any], reply: @escaping IPCServer.Reply) {
        let t = req["path"] as? String ?? ""
        guard let h = t.isEmpty ? activePath : resolvePlan(t) else { return reply(["error": "no such plan: \(t.isEmpty ? "(nothing open)" : t)"]) }
        let target = req["target"] as? String ?? ""
        guard !target.isEmpty else { return reply(["error": "target is required"]) }
        if req["focus"] as? Bool == true { show(focus: true) }
        activePath = h; updateTitle()
        // Lantern.goto answers "ok <what it found>" or an error sentence.
        web.evaluateJavaScript("Lantern.goto(\(JSON.literal(h)), \(JSON.literal(target)))") { r, e in
            if let e = e { return reply(["error": "\(e)"]) }
            let s = r as? String ?? ""
            s.hasPrefix("ok") ? reply(["message": "scrolled to " + s.dropFirst(3)]) : reply(["error": s.isEmpty ? "could not scroll" : s])
        }
    }

    private func snapshot(to out: String, reply: @escaping IPCServer.Reply) {
        web.takeSnapshot(with: nil) { img, err in
            guard let img = img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return reply(["error": err?.localizedDescription ?? "snapshot failed"]) }
            do { try png.write(to: URL(fileURLWithPath: out)) } catch { return reply(["error": "cannot write \(out): \(error.localizedDescription)"]) }
            reply(["message": "saved \(out) (\(Int(img.size.width))x\(Int(img.size.height)))"])
        }
    }
}
