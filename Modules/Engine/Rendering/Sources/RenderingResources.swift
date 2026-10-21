import Foundation
import RenderStyle

package enum RenderingResources {
    package static var bundle: Bundle { .module }
    package static let frameSlots = Int(RenderFrameSlots)
    package static let modelFrameSlots = 2
}
