import CoreGraphics
import SwiftUI

package struct PixelArtImage: View {
    package let image: CGImage

    package init(_ image: CGImage) { self.image = image }

    package var body: some View {
        Canvas { graphics, size in
            graphics.withCGContext { context in
                let fit = min(size.width / CGFloat(image.width), size.height / CGFloat(image.height))
                let scale = max(0, fit)
                let width = CGFloat(image.width) * scale
                let height = CGFloat(image.height) * scale
                guard width > 0, height > 0 else { return }
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                let rect = CGRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height)
                let device = rect.applying(context.ctm)
                let aligned = CGRect(x: device.minX.rounded(), y: device.minY.rounded(), width: device.width.rounded(), height: device.height.rounded())
                context.interpolationQuality = .none
                context.setShouldAntialias(false)
                context.draw(image, in: aligned.applying(context.ctm.inverted()))
            }
        }
    }
}
