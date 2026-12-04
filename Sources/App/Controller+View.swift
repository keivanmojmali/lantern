import AppKit

/// How things look: the color theme (View ▸ Theme, `lantern window --theme`) and line wrapping for code
/// (View ▸ Wrap Long Lines). Both are saved settings, and both are in the page's settings drawer too: the gear in the
/// title bar or Lantern ▸ Settings… (⌘,) opens it.
extension Controller: NSMenuItemValidation {
    var currentTheme: Theme { Theme.saved(SettingsDB.shared.get(.theme)) }

    /// One radio item per theme. The check mark follows the saved theme (`validateMenuItem`).
    func themeMenu() -> NSMenu {
        let m = NSMenu(title: "Theme")
        for t in Theme.all {
            let it = NSMenuItem(title: t.name, action: #selector(chooseTheme(_:)), keyEquivalent: "")
            it.target = self; it.representedObject = t.id
            m.addItem(it)
            if t == Theme.system { m.addItem(.separator()) }
        }
        return m
    }

    @objc func chooseTheme(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String, let t = Theme.find(id) else { return }
        applyTheme(t)
    }

    /// Saves the theme, matches the window's appearance to it (title bar, scrollbars, text boxes) and recolors the page.
    func applyTheme(_ t: Theme, save: Bool = true) {
        if save { SettingsDB.shared.set(.theme, t.id) }
        switch t.dark {
        case true?: NSApp.appearance = NSAppearance(named: .darkAqua)
        case false?: NSApp.appearance = NSAppearance(named: .aqua)
        case nil: NSApp.appearance = nil
        }
        pushTheme()
    }

    /// The saved theme, plus every theme for the settings drawer's list (`Theme.webList`).
    func pushTheme() { js("Lantern.setTheme(\(JSON.literal(currentTheme.web)), \(JSON.literal(Theme.webList)))") }

    /// The gear in the title bar and Lantern ▸ Settings… (⌘,): the drawer is the page's, so this only tells it.
    @objc func toggleSettings() { js("Lantern.toggleSettings()") }

    @objc func toggleWrap() {
        SettingsDB.shared.set(.wrap, SettingsDB.shared.get(.wrap) == "on" ? "off" : "on")
        pushSettings()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(chooseTheme(_:)) { item.state = (item.representedObject as? String) == currentTheme.id ? .on : .off }
        if item.action == #selector(toggleWrap) { item.state = SettingsDB.shared.get(.wrap) == "on" ? .on : .off }
        return true
    }
}
