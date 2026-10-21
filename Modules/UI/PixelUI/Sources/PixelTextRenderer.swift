import SwiftUI

package struct PixelTextRenderer: TextRenderer {
    package let color: Color
    package init(color: Color = Appearance.ink) { self.color = color }
    package func draw(layout: Text.Layout,in context: inout GraphicsContext) {
        context.addFilter(.alphaThreshold(min: 0.5,color: color))
        context.drawLayer { layer in
            for line in layout { layer.draw(line) }
        }
    }
}
