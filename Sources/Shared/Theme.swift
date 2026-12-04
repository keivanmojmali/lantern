import Foundation

/// The color themes the viewer offers (View ▸ Theme, `lantern window --theme`). This list owns the ids, names and
/// whether each is dark; the colors themselves live in `Resources/web/themes.css`, one `[data-palette=<id>]` block each
/// (a unit test checks the two agree). Pure, so it is unit-tested.
struct Theme: Equatable {
    let id: String
    let name: String
    /// nil follows macOS (light or dark); otherwise the window's appearance is forced to match the colors.
    let dark: Bool?

    static let system = Theme(id: "system", name: "System (Lantern Light or Dark)", dark: nil)
    static let all: [Theme] = [
        system,
        Theme(id: "light", name: "Lantern Light", dark: false),
        Theme(id: "dark", name: "Lantern Dark", dark: true),
        Theme(id: "sepia", name: "Sepia", dark: false),
        Theme(id: "solarized-light", name: "Solarized Light", dark: false),
        Theme(id: "solarized-dark", name: "Solarized Dark", dark: true),
        Theme(id: "nord", name: "Nord", dark: true),
        Theme(id: "dracula", name: "Dracula", dark: true),
    ]

    /// The theme a setting or a CLI argument names: its id or its name, any case. nil when nothing matches.
    static func find(_ s: String) -> Theme? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        return all.first { $0.id == t || $0.name.lowercased() == t }
    }

    /// The saved theme. An unknown value (hand-edited settings, a theme removed later) falls back to `system`.
    static func saved(_ value: String) -> Theme { find(value) ?? system }

    static var ids: String { all.map(\.id).joined(separator: ", ") }

    /// The settings drawer's list, in menu order: `[{id, name, dark?}]`.
    static var webList: [[String: Any]] { all.map { t in var d = t.web; d["name"] = t.name; return d } }

    /// What the page needs: `Lantern.setTheme({id, dark})`. `dark` is absent for `system` (the page follows macOS).
    var web: [String: Any] {
        var d: [String: Any] = ["id": id]
        if let dark = dark { d["dark"] = dark }
        return d
    }
}
