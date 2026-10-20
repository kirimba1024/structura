import Voxel
import Meshing
import Rendering
import WorldModel
import AppKit
import simd

package struct GizmoProjection {
    package struct Ring {
        package let axis: Int
        package let label: String
        package let continuous: Bool
        package let plane: RotationPlane
        package let points: [CGPoint]
        package let rear: [Bool]
        package let grabberAngle: Double
        package let grabber: CGPoint
        package let value: Double
        package init(axis: Int, label: String, continuous: Bool, plane: RotationPlane, points: [CGPoint], rear: [Bool], grabberAngle: Double, grabber: CGPoint,value: Double = 0) {
            self.axis = axis
            self.label = label
            self.continuous = continuous
            self.plane = plane
            self.points = points
            self.rear = rear
            self.grabberAngle = grabberAngle
            self.grabber = grabber
            self.value = value
        }
    }
    package let camera: CameraSnapshot
    package let bounds: CGRect
    package let center: SIMD3<Double>
    package let radius: Double
    package let rings: [Ring]
    package struct Look {
        package let origin: SIMD3<Double>
        package let end: SIMD3<Double>
        package let anchor: CGPoint
        package let point: CGPoint
    }
    package let look: Look?

    package init?(camera: CameraSnapshot,bounds: CGRect,center: SIMD3<Double>,extent: Double,pose: EntityPose?,pitch: Bool,axes: Set<BlockAxis> = BlockAxis.all,lookOrigin: SIMD3<Double>? = nil,discrete: Bool = false) {
        self.camera = camera; self.bounds = bounds; self.center = center
        guard bounds.width > 1,bounds.height > 1,let projected = Self.project(center,camera: camera,bounds: bounds),
              bounds.insetBy(dx: -120,dy: -120).contains(projected) else { return nil }
        let depth = Double(simd_dot(SIMD3<Float>(center-camera.position),camera.forward))
        let units = camera.orthographicSpan.map { Double($0)/bounds.height }
            ?? depth*Double(CameraSnapshot.tangent)*2/bounds.height
        guard units.isFinite,units > 0 else { return nil }
        radius = max(80,min(150,extent/units+24))*units
        var planes: [(Int,String,SIMD3<Double>,SIMD3<Double>,Double)] = []
        if let pose,!discrete {
            planes.append((1,"Facing",SIMD3(1,0,0),SIMD3(0,0,1),pose.yaw*Double.pi/180+Double.pi/2))
        } else {
            planes = [(0,"X",SIMD3(0,1,0),SIMD3(0,0,1),Double.pi/4),
                      (1,"Y",SIMD3(1,0,0),SIMD3(0,0,1),-Double.pi/6),
                      (2,"Z",SIMD3(1,0,0),SIMD3(0,1,0),Double.pi*3/4)]
            planes.removeAll { !axes.contains(BlockAxis.allCases[$0.0]) }
        }
        let radius = radius
        rings = planes.compactMap { axis,label,u,v,angle in
            let ringCenter = pose?.position ?? center
            let plane = RotationPlane(center: ringCenter,u: u,v: v,radius: radius)
            let vertices = (0...120).map { plane.point(at: Double($0)*Double.pi/60) }
            let points = vertices.compactMap { Self.project($0,camera: camera,bounds: bounds) }
            guard points.count == vertices.count,let grabber = Self.project(plane.point(at: angle),camera: camera,bounds: bounds) else { return nil }
            let rear = vertices.map { simd_dot($0-ringCenter,SIMD3<Double>(camera.forward)) > 0 }
            let value = pose.map { atan2(sin($0.yaw*Double.pi/180),cos($0.yaw*Double.pi/180))*180/Double.pi } ?? 0
            return Ring(axis: axis,label: label,continuous: pose != nil && !discrete,plane: plane,points: points,rear: rear,grabberAngle: angle,grabber: grabber,value: value)
        }
        if let pose,pitch,!discrete {
            let origin = lookOrigin ?? pose.position+SIMD3(0,0.6,0)
            let end = origin+EntityLook.direction(yaw: pose.yaw,pitch: pose.pitch)*max(units*70,extent*0.8)
            if let anchor = Self.project(origin,camera: camera,bounds: bounds),let point = Self.project(end,camera: camera,bounds: bounds) {
                look = Look(origin: origin,end: end,anchor: anchor,point: point)
            } else { look = nil }
        } else { look = nil }
    }

    package func project(_ point: SIMD3<Double>) -> CGPoint? { Self.project(point,camera: camera,bounds: bounds) }
    package func ray(at point: CGPoint) -> BlockRay {
        camera.ray(x: Double((point.x-bounds.minX)*2/bounds.width-1),y: Double((point.y-bounds.minY)*2/bounds.height-1))
    }
    package func tangent(of ring: Ring,at angle: Double) -> SIMD2<Double> {
        guard let a = project(ring.plane.point(at: angle-0.01)),let b = project(ring.plane.point(at: angle+0.01)) else { return .zero }
        return SIMD2(Double(b.x-a.x),Double(b.y-a.y))/0.02
    }

    package func tab(on ring: Ring,direction: CGPoint) -> (start: CGPoint,end: CGPoint)? {
        func score(_ angle: Double) -> Double {
            guard let point = project(ring.plane.point(at: angle)) else { return -.infinity }
            return point.x*direction.x+point.y*direction.y
        }
        let step = 2*Double.pi/72
        let angle = (0..<72).map { Double($0)*step }.max { score($0) < score($1) } ?? 0
        var lower = angle-step,upper = angle+step
        for _ in 0..<28 {
            let a = (2*lower+upper)/3,b = (lower+2*upper)/3
            if score(a) < score(b) { lower = a } else { upper = b }
        }
        guard let start = project(ring.plane.point(at: (lower+upper)/2)) else { return nil }
        return (start,CGPoint(x: start.x+direction.x*22,y: start.y+direction.y*22))
    }

    package func translation(axis: Int,origin: SIMD3<Double>,displacement: CGPoint) -> Double? {
        guard let center = project(origin) else { return nil }
        let start = ray(at: center),end = ray(at: CGPoint(x: center.x+displacement.x,y: center.y+displacement.y))
        guard ConstraintDrag.visible(axis: axis,facing: start.direction,previous: true),
              let drag = ConstraintDrag(anchor: origin,axes: [axis],facing: -SIMD3<Double>(camera.forward),rayOrigin: start.origin,rayDirection: start.direction) else { return nil }
        return drag.offset(origin: end.origin,direction: end.direction)?[axis]
    }

    private static func project(_ point: SIMD3<Double>,camera: CameraSnapshot,bounds: CGRect) -> CGPoint? {
        guard let projected = camera.project(point),projected.x.isFinite,projected.y.isFinite else { return nil }
        return CGPoint(x: bounds.minX+(Double(projected.x)+1)*bounds.width/2,y: bounds.minY+(Double(projected.y)+1)*bounds.height/2)
    }
}
