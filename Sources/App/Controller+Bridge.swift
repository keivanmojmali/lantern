import AppKit
import WebKit

/// The web view bridge. Native → web is `js("Lantern.<fn>(...)")`; web → native is `U.post({t: ...})` (Resources/web/util.js),
/// handled in `userContentController`.
extension Controller {
    /// Run JavaScript in the page, queueing it until the page has loaded.
    func js(_ code: String) {
        guard ready else { queued.append(code); return }
        web.evaluateJavaScript(code) { _, error in
            if let error = error { Log.web.error("web call failed: \(error.localizedDescription, privacy: .public)") }
        }
    }

    func toast(_ message: String) { js("Lantern.toast(\(JSON.literal(message)))") }

    func pushSettings() { js("Lantern.setSettings(\(JSON.literal(SettingsDB.shared.webValues)))") }

    func jsCmd(_ c: String) { js("Lantern.cmd(\(JSON.literal(c)))") }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let s = m.body as? String, let d = s.data(using: .utf8), let msg = JSON.object(d), let t = msg["t"] as? String else {
            Log.web.error("malformed message from the web view"); return
        }
        let path = msg["path"] as? String ?? ""
        switch t {
        case "closePlan": closePlan(path)
        case "closeAll": closeAll()
        case "openRef": openRef(msg["ref"] as? String ?? "", from: path)
        case "copy":
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(msg["text"] as? String ?? "", forType: .string)
        case "openDialog": openDialog()
        case "answer": saveAnswer(path, id: msg["id"] as? String ?? "", text: msg["text"] as? String ?? "", sent: msg["sent"] as? Bool ?? false)
        case "comments": saveComments(path, notes: msg["notes"], submitted: msg["submitted"] as? Bool ?? false)
        case "reviewLoad": loadReviewDiff(path, scope: msg["scope"] as? String ?? "", ignoreWhitespace: msg["ws"] as? String == "hide")
        case "reviewState": saveReviewState(path, msg)
        case "reviewOpenFile": openReviewFile(path, file: msg["file"] as? String ?? "", line: (msg["line"] as? NSNumber)?.intValue)
        case "setting":
            if SettingsDB.shared.setFromWeb(msg["k"] as? String ?? "", msg["v"] as? String ?? "") { pushSettings() }
        // The settings drawer's theme list. Not a web-writable setting: native also sets the window's appearance.
        case "theme": if let t = Theme.find(msg["id"] as? String ?? "") { applyTheme(t) }
        case "openPrivacy": openPrivacySettings()
        case "recheckAccess": checkAccess()
        case "openURL": openURL(msg["url"] as? String ?? "", from: path)
        case "active": activePath = path; updateTitle()
        default: Log.web.error("unknown web message: \(t, privacy: .public)")
        }
    }
}
