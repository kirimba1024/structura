import WorldModel
import Foundation
import simd

package enum EntityLook {
    package static func direction(yaw: Double,pitch: Double) -> SIMD3<Double> {
        let y = yaw*Double.pi/180,p = pitch*Double.pi/180
        return SIMD3(-sin(y)*cos(p),-sin(p),cos(y)*cos(p))
    }
    package static func angles(from origin: SIMD3<Double>,to point: SIMD3<Double>,yaw: Double) -> SIMD2<Double>? {
        let delta = point-origin,length = simd_length(delta)
        guard length.isFinite,length > 0.05 else { return nil }
        let horizontal = hypot(delta.x,delta.z)
        return SIMD2(horizontal > 0.0001 ? atan2(-delta.x,delta.z)*180/Double.pi : yaw,atan2(-delta.y,horizontal)*180/Double.pi)
    }
}
