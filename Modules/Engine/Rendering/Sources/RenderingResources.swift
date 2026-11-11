import Foundation
import RenderStyle

package enum RenderingResources {
    package static var bundle: Bundle { .module }
    package static let frameSlots = Int(RenderFrameSlots)
    package static let modelFrameSlots = 2
    package static let editorSky = SIMD3<Double>(0.57, 0.77, 0.86)
}
