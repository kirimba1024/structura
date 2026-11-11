import Foundation
import Minecraft

package enum CoordinateLimits {
    package static let horizontal = WorldLimits.horizontal
    package static let height = WorldLimits.height

    package static func contains(_ point: BlockPosition) -> Bool {
        WorldLimits.contains(x: point.x, y: point.y, z: point.z)
    }

    package static func contains(_ point: SIMD3<Double>) -> Bool {
        WorldLimits.contains(x: point.x, y: point.y, z: point.z)
    }
}

package enum DocumentLimits {
    package static let cells = 1 << 26
    package static let columns = 4096
}
