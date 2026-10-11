import Foundation
import CoreGraphics

package enum PixelImage {
    package static func rgba(_ pixels: Data,width: Int,height: Int) -> CGImage? {
        guard width > 0,height > 0 else { return nil }
        let row = width.multipliedReportingOverflow(by: 4)
        let size = row.partialValue.multipliedReportingOverflow(by: height)
        guard !row.overflow,!size.overflow,pixels.count == size.partialValue,
              let provider = CGDataProvider(data: pixels as CFData),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: width,height: height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: row.partialValue,
                       space: space,bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),provider: provider,
                       decode: nil,shouldInterpolate: false,intent: .defaultIntent)
    }
}
