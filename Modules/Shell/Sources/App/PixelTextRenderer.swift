import Meshing
import SwiftUI

struct PixelTextRenderer: TextRenderer {
    func draw(layout: Text.Layout,in context: inout GraphicsContext) {
        context.addFilter(.alphaThreshold(min: 0.5,color: Appearance.ink))
        context.drawLayer { layer in
            for line in layout { layer.draw(line) }
        }
    }
}
