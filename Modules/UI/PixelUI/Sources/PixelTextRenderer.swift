import SwiftUI

package struct PixelTextRenderer: TextRenderer {
    package init() {}
    package func draw(layout: Text.Layout,in context: inout GraphicsContext) {
        context.addFilter(.alphaThreshold(min: 0.5,color: Appearance.ink))
        context.drawLayer { layer in
            for line in layout { layer.draw(line) }
        }
    }
}
