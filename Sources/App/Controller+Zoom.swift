import AppKit

/// Zoom: the − 100% + control at the top right of the title bar, the View menu items, and `lantern window --zoom`.
/// It is the web view's page zoom, so documents, diffs and popovers all scale together; the level is saved.
extension Controller {
    private enum Segment: Int { case out = 0, reset, `in` }
    /// Wide enough for "300%" in the small control size, so the control doesn't resize as the label changes.
    private static let labelWidth: CGFloat = 46
    private static let accessoryHeight: CGFloat = 28   // the height of a toolbar-less title bar
    private static let accessoryPadding: CGFloat = 8

    /// Adds the zoom control to the trailing end of the title bar. A native control rather than a button in the page:
    /// the title bar sits over the top of the web view and would take its clicks.
    func buildZoomControl() {
        let c = NSSegmentedControl(labels: ["", Zoom.label(Zoom.actualSize), ""], trackingMode: .momentary,
                                   target: self, action: #selector(zoomSegment(_:)))
        c.controlSize = .small
        c.segmentStyle = .roundRect
        c.setImage(NSImage(systemSymbolName: "minus", accessibilityDescription: "Zoom out"), forSegment: Segment.out.rawValue)
        c.setImage(NSImage(systemSymbolName: "plus", accessibilityDescription: "Zoom in"), forSegment: Segment.in.rawValue)
        c.setWidth(Controller.labelWidth, forSegment: Segment.reset.rawValue)
        c.setToolTip("Zoom out (⌘−)", forSegment: Segment.out.rawValue)
        c.setToolTip("Actual size (⌘0)", forSegment: Segment.reset.rawValue)
        c.setToolTip("Zoom in (⌘=)", forSegment: Segment.in.rawValue)
        c.sizeToFit()

        let pad = Controller.accessoryPadding
        let box = NSView(frame: NSRect(x: 0, y: 0, width: c.frame.width + pad * 2, height: Controller.accessoryHeight))
        c.setFrameOrigin(NSPoint(x: pad, y: ((Controller.accessoryHeight - c.frame.height) / 2).rounded()))
        box.addSubview(c)
        let acc = NSTitlebarAccessoryViewController()
        acc.view = box
        acc.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(acc)
        zoomControl = c
        applyZoom(Zoom.parse(SettingsDB.shared.get(.zoom)), save: false)
    }

    @objc func zoomSegment(_ c: NSSegmentedControl) {
        switch Segment(rawValue: c.selectedSegment) {
        case .out: zoomOut()
        case .reset: zoomReset()
        case .in: zoomIn()
        case nil: break
        }
    }

    @objc func zoomIn() { applyZoom(Zoom.step(web.pageZoom, by: 1)) }
    @objc func zoomOut() { applyZoom(Zoom.step(web.pageZoom, by: -1)) }
    @objc func zoomReset() { applyZoom(Zoom.actualSize) }

    /// Sets the page zoom, updates the control and tells the page (it keeps the title-bar strip the same height).
    func applyZoom(_ z: Double, save: Bool = true) {
        let z = Zoom.clamp(z)
        web.pageZoom = z
        zoomControl?.setLabel(Zoom.label(z), forSegment: Segment.reset.rawValue)
        if save { SettingsDB.shared.set(.zoom, String(z)) }
        pushZoom()
    }

    func pushZoom() { js("Lantern.setZoom(\(JSON.literal(web.pageZoom)))") }

    /// `window` request's `zoom` field. Returns an error message for a value `Zoom.resolve` doesn't understand.
    func zoomCmd(_ value: String) -> String? {
        guard let z = Zoom.resolve(value, from: web.pageZoom) else {
            return "zoom must be in, out, reset, a percentage (125%) or a factor (1.25)"
        }
        applyZoom(z); return nil
    }
}
