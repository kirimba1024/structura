import Voxel
import Meshing
import MapsCore
import Foundation
import simd

package struct RotationPlane: Sendable {
    package let center: SIMD3<Double>
    package let u: SIMD3<Double>
    package let v: SIMD3<Double>
    package let radius: Double
    package var normal: SIMD3<Double> { simd_cross(u,v) }

    package func point(at angle: Double,radius scale: Double = 1) -> SIMD3<Double> {
        center+radius*scale*(u*cos(angle)+v*sin(angle))
    }

    package func angle(for ray: BlockRay) -> Double? {
        let denominator = simd_dot(ray.direction,normal)
        guard denominator.isFinite,abs(denominator) > 1e-6 else { return nil }
        let distance = simd_dot(center-ray.origin,normal)/denominator
        guard distance.isFinite,distance >= 0 else { return nil }
        let offset = ray.origin-center+ray.direction*distance
        let x = simd_dot(offset,u),y = simd_dot(offset,v)
        guard x.isFinite,y.isFinite,x*x+y*y > radius*radius*1e-6 else { return nil }
        return atan2(y,x)
    }
    package init(center: SIMD3<Double>, u: SIMD3<Double>, v: SIMD3<Double>, radius: Double) {
        self.center = center
        self.u = u
        self.v = v
        self.radius = radius
    }
}

package struct RotationGesture: Sendable {
    private enum Tracking: Sendable {
        case plane(last: Double)
        case tangent(start: SIMD2<Double>,direction: SIMD2<Double>,scale: Double)
    }
    package let plane: RotationPlane
    private var tracking: Tracking
    package private(set) var radians = 0.0

    package init(plane: RotationPlane,ray: BlockRay,point: SIMD2<Double>,tangent: SIMD2<Double>,fallbackScale: Double) {
        self.plane = plane
        if abs(simd_dot(ray.direction,plane.normal)) >= 0.15,let angle = plane.angle(for: ray) {
            tracking = .plane(last: angle)
        } else {
            let length = simd_length(tangent)
            let direction = length > 8 ? tangent/length : SIMD2<Double>(0,1)
            tracking = .tangent(start: point,direction: direction,scale: max(24,length > 8 ? length : fallbackScale))
        }
    }

    package mutating func update(ray: BlockRay,point: SIMD2<Double>) -> Double {
        switch tracking {
        case .plane(let last):
            guard let angle = plane.angle(for: ray) else { return radians }
            let change = atan2(sin(angle-last),cos(angle-last))
            radians += change
            tracking = .plane(last: angle)
        case .tangent(let start,let direction,let scale):
            let amount = simd_dot(point-start,direction)/scale
            if amount.isFinite { radians = amount }
        }
        return radians
    }

    package func degrees(step: Double?) -> Double {
        let degrees = radians*180/Double.pi
        guard let step,step > 0,step.isFinite else { return degrees }
        return (degrees/step).rounded()*step
    }

    package mutating func limit(to range: ClosedRange<Double>) {
        let limited = max(range.lowerBound,min(range.upperBound,radians*180/Double.pi))*Double.pi/180
        if case .tangent(let start,let direction,let scale) = tracking {
            tracking = .tangent(start: start+direction*(radians-limited)*scale,direction: direction,scale: scale)
        }
        radians = limited
    }
}
