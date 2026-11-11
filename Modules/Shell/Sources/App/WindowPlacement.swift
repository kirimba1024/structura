import AppKit
import Meshing

enum WindowPlacement {
    static func constrained(_ frame: NSRect, to visibleFrame: NSRect) -> NSRect {
        let area = visibleFrame.insetBy(dx: 8, dy: 8)
        let width = min(frame.width, area.width)
        let height = min(frame.height, area.height)
        return NSRect(
            x: min(area.maxX - width, max(area.minX, frame.minX)), y: min(area.maxY - height, max(area.minY, frame.minY)), width: width, height: height)
    }
    static func initialFrame(visibleFrame: NSRect) -> NSRect {
        let area = visibleFrame.insetBy(dx: min(16, visibleFrame.width / 20), dy: min(24, visibleFrame.height / 20))
        let size = NSSize(width: area.width, height: area.height)
        return NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height)
    }
}
