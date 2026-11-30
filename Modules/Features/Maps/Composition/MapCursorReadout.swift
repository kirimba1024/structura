import PixelUI
import SwiftUI

struct MapCursorReadout: View {
    let text: String
    let rect: CGRect

    static func rect(in size: CGSize) -> CGRect? {
        let width = min(size.width - 8, 232)
        guard width > 0, size.height >= 24 else { return nil }
        return CGRect(x: size.width - width - 4, y: size.height - 22, width: width, height: 18)
    }

    var body: some View {
        Text(text).font(.system(size: 11, design: .monospaced)).foregroundStyle(Appearance.ink).lineLimit(1).minimumScaleFactor(0.8)
            .padding(.horizontal, 4).frame(height: rect.height)
            .background(Appearance.paper.opacity(0.94)).frame(width: rect.width, alignment: .trailing)
            .allowsHitTesting(false).accessibilityHidden(true)
            .position(x: rect.midX, y: rect.midY)
    }
}
