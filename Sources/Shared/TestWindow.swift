import Foundation
import CoreGraphics

/// Where a test run (`LANTERN_TEST=1`) puts its window: past the left edge of every display, so it can never cover the
/// user's work whatever their monitor layout (a fixed x like -4000 lands on a display placed far enough left). The app
/// also makes that window transparent and click-through and keeps it behind other windows. Pure, so it is unit-tested.
enum TestWindow {
    /// Extra room between the window and the leftmost display.
    static let margin: CGFloat = 2000

    /// The origin (bottom-left, global coordinates) for a window of `size` given the displays' frames.
    static func origin(screens: [CGRect], size: CGSize) -> CGPoint {
        let minX = screens.map(\.minX).min() ?? 0, minY = screens.map(\.minY).min() ?? 0
        return CGPoint(x: minX - size.width - margin, y: minY)
    }

    /// True when a window frame touches none of the displays.
    static func isOffScreen(_ frame: CGRect, screens: [CGRect]) -> Bool { !screens.contains { $0.intersects(frame) } }
}
