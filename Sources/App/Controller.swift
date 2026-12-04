import AppKit
import WebKit

/// Owns the window, the web view and every open tab (documents and git reviews). The pieces live in extensions:
/// Controller+Bridge (web view messages), +Plans (documents and file watching), +Review (git review), +IPC (socket
/// commands from the CLI), +System (macOS permissions, dialogs), +View (theme, line wrap), +Zoom.
final class Controller: NSObject, WKScriptMessageHandler, WKNavigationDelegate, NSWindowDelegate {
    enum Tuning {
        /// One watch tick: file mtimes are checked this often.
        static let tick: TimeInterval = 0.2
        /// Reviews re-check git every this many ticks (2s): git is slower than a stat.
        static let reviewRefreshTicks = 10
        /// Open folders are re-scanned for new .md files every this many ticks (1s).
        static let folderScanTicks = 5
        /// How deep an opened folder is scanned for markdown.
        static let folderDepth = 3
        static let windowSize = NSSize(width: 1000, height: 780)
        static let minWindowSize = NSSize(width: 320, height: 300)
        /// `close` with no path replies first, then closes: the reply must leave before the app terminates.
        static let closeAllDelay: TimeInterval = 0.05
    }

    struct Plan {
        var path: String
        var content = ""
        var hash = ""
        var mtime = Date.distantPast
        var size = 0
        var missing = false
        var folder: String?
        var pendingNew = false
    }
    struct Review { var data: ReviewData; var baseArg: String? }

    var window: LWindow!
    var web: LWebView!
    var ready = false
    var queued: [String] = []
    var plans: [String: Plan] = [:]
    var order: [String] = []                        // tab order: document paths and "git:<repo>" review keys
    var activePath: String?
    var folders: [String: Set<String>] = [:]        // folder -> known files
    var dismissed = Set<String>()                   // closed by the user: a folder rescan must not reopen them
    var tick = 0
    var scanning = false
    /// All file and git reads happen here: a macOS privacy prompt or a slow repo must never freeze the UI.
    let io = DispatchQueue(label: "lantern.io")
    var answers: [String: [String: Answer]] = [:]   // plan path -> box id -> answer
    var notes: [String: NoteSet] = [:]              // plan path -> highlight comments
    var reviews: [String: Review] = [:]             // "git:<repo>" -> git review
    var reviewStates: [String: ReviewState] = [:]   // "git:<repo>" -> comments, viewed files
    var reviewing = false
    var timer: Timer?
    var zoomControl: NSSegmentedControl?

    override init() {
        super.init()
        buildWindow()
        timer = Timer.scheduledTimer(withTimeInterval: Tuning.tick, repeats: true) { [weak self] _ in self?.watch() }
    }

    // MARK: window

    func buildWindow() {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(self, name: "lantern")
        cfg.setURLSchemeHandler(AssetScheme(), forURLScheme: "lantern-asset")
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        web = LWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.registerForDraggedTypes([.fileURL])
        web.onDrop = { [weak self] paths in self?.open(paths: paths, focus: true) }
        window = LWindow(contentRect: NSRect(origin: .zero, size: Tuning.windowSize),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        window.contentView = web
        window.delegate = self
        if Env.isTest { hideTestWindow() }
        window.isReleasedWhenClosed = false
        window.minSize = Tuning.minWindowSize
        window.setFrameAutosaveName(Env.isTest ? "LanternTest" : "LanternMain")
        buildZoomControl()
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "web") else {
            Log.app.fault("web/index.html is missing from the app bundle"); return
        }
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func styleForWindowMode() {
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovable = true
        window.isMovableByWindowBackground = true
        window.hasShadow = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        pushSettings()
        pushTheme()
        pushZoom()
        checkAccess()
        for p in order where plans[p]?.hash.isEmpty == false { push(p, isNew: false) }
        for k in order where reviews[k] != nil { pushReview(k) }
        if let a = activePath { js("Lantern.activate(\(JSON.literal(a)))") }
        queued.forEach { web.evaluateJavaScript($0) }; queued = []
    }

    func show(focus: Bool) {
        styleForWindowMode()
        if Env.isTest {
            if !window.isVisible { window.setContentSize(Tuning.windowSize); parkTestWindow() }
            window.orderBack(nil)   // behind every other window, never activated
            return
        }
        if !window.isVisible { window.center() }
        if focus { NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil) }
        else { window.orderFrontRegardless() }
    }

    /// Test runs (`LANTERN_TEST=1`) must never show up on the user's screen: the window is fully transparent, ignores
    /// the mouse, has no shadow and sits off every display. WebKit stops rendering a page it thinks nobody can see,
    /// so occlusion detection is switched off where the (private) switch exists, or snapshots and timers would stall.
    func hideTestWindow() {
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.hasShadow = false
        window.collectionBehavior.insert([.transient, .ignoresCycle])
        // KVC finds the `_set…:` setter and unboxes the Bool (perform(_:with:) would pass an object, read as true)
        if web.responds(to: NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")) {
            web.setValue(false, forKey: "windowOcclusionDetectionEnabled")
        }
        parkTestWindow()
    }

    /// Move the test window past the left edge of every display (`TestWindow`), keeping its size.
    func parkTestWindow() {
        window.setFrameOrigin(TestWindow.origin(screens: NSScreen.screens.map(\.frame), size: window.frame.size))
    }

    /// Resize / move / minimize Lantern's own window. x,y are from the top-left of the main screen.
    func windowCmd(_ req: [String: Any]) -> [String: Any] {
        func num(_ k: String) -> CGFloat? { (req[k] as? NSNumber).map { CGFloat(truncating: $0) } }
        if let z = req["zoom"] as? String, let err = zoomCmd(z) { return ["error": err] }
        if let t = req["theme"] as? String, !t.isEmpty {
            guard let theme = Theme.find(t) else { return ["error": "unknown theme: \(t) (use \(Theme.ids))"] }
            applyTheme(theme)
        }
        switch req["state"] as? String {
        case "minimize": window.miniaturize(nil)
        case "restore": window.deminiaturize(nil)
        case "fullscreen": window.toggleFullScreen(nil)
        default: break
        }
        let screenH = NSScreen.screens.first?.frame.height ?? 0
        let f = window.frame
        let w = max(num("width") ?? f.width, window.minSize.width), h = max(num("height") ?? f.height, window.minSize.height)
        if req["center"] as? Bool == true { window.setContentSize(NSSize(width: w, height: h)); window.center() }
        else {
            let x = num("x") ?? f.minX, y = num("y") ?? (screenH - f.maxY)
            window.setFrame(NSRect(x: x, y: screenH - y - h, width: w, height: h), display: true)
        }
        if Env.isTest { parkTestWindow() }   // a resize or --center must not bring the test window on screen
        let nf = window.frame
        return ["message": "window \(Int(nf.width))x\(Int(nf.height)) at \(Int(nf.minX)),\(Int(screenH - nf.maxY)), zoom \(Zoom.label(web.pageZoom)), theme \(currentTheme.id)"]
    }

    func updateTitle() {
        window.title = "Lantern" + (activePath.map { " — " + ($0 as NSString).lastPathComponent } ?? "")
    }

    // MARK: tabs

    /// Resolve an absolute path, 1-based tab index, review repo, or part of a file name to an open tab.
    func resolvePlan(_ t: String) -> String? {
        if let i = Int(t), i >= 1, i <= order.count { return order[i - 1] }
        if plans[t] != nil || reviews[t] != nil { return t }
        if reviews["git:" + t] != nil { return "git:" + t }
        return order.first { ($0 as NSString).lastPathComponent.localizedCaseInsensitiveContains(t) }
    }

    func activate(_ key: String) {
        activePath = key
        js("Lantern.activate(\(JSON.literal(key)))")
        updateTitle()
    }

    func closePlan(_ path: String) {
        guard plans[path] != nil || reviews[path] != nil else { return }
        plans[path] = nil; reviews[path] = nil; reviewStates[path] = nil; order.removeAll { $0 == path }; dismissed.insert(path)
        js("Lantern.remove(\(JSON.literal(path)))")
        if activePath == path { activePath = order.first }
        updateTitle()
        if order.isEmpty { closeAll() }
    }

    func closeAll() {
        for path in order { js("Lantern.remove(\(JSON.literal(path)))") }
        window.orderOut(nil)
        plans = [:]; reviews = [:]; reviewStates = [:]; order = []; folders = [:]; activePath = nil
        if !Env.isTest { NSApp.terminate(nil) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { closeAll(); return false }
}
