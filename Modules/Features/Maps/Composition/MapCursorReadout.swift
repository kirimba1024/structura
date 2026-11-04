import AppKit
import PixelUI
import SwiftUI

struct MapCursorReadout: View {
    let text: String
    let rect: CGRect

    static func rect(for text: String, at point: CGPoint, in size: CGSize) -> CGRect? {
        let measured = (text as NSString).size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]).width
        let width = min(size.width - 8, ceil(measured) + 8)
        guard width > 0, size.height >= 24 else { return nil }
        return CGRect(x: max(4, min(size.width - width - 4, point.x + 8)), y: max(4, min(size.height - 22, point.y + 14)), width: width, height: 18)
    }

    var body: some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Appearance.ink).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 4).frame(width: rect.width, height: rect.height)
            .background(Appearance.paper.opacity(0.94)).allowsHitTesting(false).accessibilityHidden(true)
            .position(x: rect.midX, y: rect.midY)
    }
}
