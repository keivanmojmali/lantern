import Foundation

/// The viewer's zoom level: a page-zoom factor where 1 is 100%. Pure, so the stepping rules are unit-tested.
enum Zoom {
    /// The levels the − / + buttons and ⌘− / ⌘= step through (the same ladder browsers use).
    static let steps: [Double] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]
    static let actualSize: Double = 1
    static var minimum: Double { steps[0] }
    static var maximum: Double { steps[steps.count - 1] }
    /// Two levels this close count as the same step, so 0.67 typed as 67% still steps to its neighbours.
    private static let epsilon = 0.005

    /// The next level up (`by` > 0) or down (`by` < 0) from `z`. A level between steps moves to the nearest step in
    /// that direction; at either end it stays put.
    static func step(_ z: Double, by dir: Int) -> Double {
        if dir > 0 { return steps.first { $0 > z + epsilon } ?? maximum }
        if dir < 0 { return steps.last { $0 < z - epsilon } ?? minimum }
        return clamp(z)
    }

    static func clamp(_ z: Double) -> Double { min(max(z, minimum), maximum) }

    /// A zoom command or level: `in`, `out`, `reset`, a percentage (`125`, `125%`) or a factor (`1.25`).
    /// Returns nil for anything else. Numbers are clamped to the supported range.
    static func resolve(_ s: String, from current: Double) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces).lowercased()
        switch t {
        case "in", "+": return step(current, by: 1)
        case "out", "-": return step(current, by: -1)
        case "reset", "actual", "100%": return actualSize
        default:
            let pct = t.hasSuffix("%")
            guard let n = Double(pct ? String(t.dropLast()) : t), n.isFinite, n > 0 else { return nil }
            return clamp(pct || n > maximum ? n / 100 : n)   // 3 is a factor, 125 is a percentage
        }
    }

    /// A saved level, or 100% when the setting is empty or not a number.
    static func parse(_ saved: String) -> Double { Double(saved).map(clamp) ?? actualSize }

    /// What the zoom button shows, e.g. `125%`.
    static func label(_ z: Double) -> String { "\(Int((z * 100).rounded()))%" }
}
