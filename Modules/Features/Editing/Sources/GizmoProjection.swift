import Voxel
import Meshing
import MapsCore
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
        package init(axis: Int, label: String, continuous: Bool, plane: RotationPlane, points: [CGPoint], rear: [Bool], grabberAngle: Double, grabber: CGPoint) {
            self.axis = axis
            self.label = label
            self.continuous = continuous
            self.plane = plane
            self.points = points
            self.rear = rear
            self.grabberAngle = grabberAngle
            self.grabber = grabber
        }
    }
    package let camera: CameraSnapshot
    package let bounds: CGRect
    package let center: SIMD3<Double>
    package let radius: Double
    package let rings: [Ring]

    package init?(camera: CameraSnapshot,bounds: CGRect,center: SIMD3<Double>,extent: Double,pose: EntityPose?,pitch: Bool,axes: Set<BlockAxis> = Set(BlockAxis.allCases)) {
        self.camera = camera; self.bounds = bounds; self.center = center
        guard bounds.width > 1,bounds.height > 1,let projected = Self.project(center,camera: camera,bounds: bounds),
              bounds.insetBy(dx: -120,dy: -120).contains(projected) else { return nil }
        let depth = Double(simd_dot(SIMD3<Float>(center-camera.position),camera.forward))
        let units = camera.orthographicSpan.map { Double($0)/bounds.height }
            ?? depth*Double(CameraSnapshot.tangent)*2/bounds.height
        guard units.isFinite,units > 0 else { return nil }
        radius = max(80,min(150,extent/units+24))*units
        let yaw = (pose?.yaw ?? 0)*Double.pi/180
        var planes: [(Int,String,SIMD3<Double>,SIMD3<Double>,Double)] = []
        if let pose {
            planes.append((1,"Y · Yaw",SIMD3(1,0,0),SIMD3(0,0,1),pose.yaw*Double.pi/180))
            if pitch { planes.append((0,"X · Pitch",SIMD3(-sin(yaw),0,cos(yaw)),SIMD3(0,-1,0),pose.pitch*Double.pi/180)) }
        } else {
            planes = [(0,"X",SIMD3(0,1,0),SIMD3(0,0,1),Double.pi/4),
                      (1,"Y",SIMD3(1,0,0),SIMD3(0,0,1),-Double.pi/6),
                      (2,"Z",SIMD3(1,0,0),SIMD3(0,1,0),Double.pi*3/4)]
            planes.removeAll { !axes.contains(BlockAxis.allCases[$0.0]) }
        }
        let radius = radius
        rings = planes.compactMap { axis,label,u,v,angle in
            let plane = RotationPlane(center: center,u: u,v: v,radius: radius)
            let vertices = (0...120).map { plane.point(at: Double($0)*Double.pi/60) }
            let points = vertices.compactMap { Self.project($0,camera: camera,bounds: bounds) }
            guard points.count == vertices.count,let grabber = Self.project(plane.point(at: angle,radius: 1.1),camera: camera,bounds: bounds) else { return nil }
            let rear = vertices.map { simd_dot($0-center,SIMD3<Double>(camera.forward)) > 0 }
            return Ring(axis: axis,label: label,continuous: pose != nil,plane: plane,points: points,rear: rear,grabberAngle: angle,grabber: grabber)
        }
    }

    package func project(_ point: SIMD3<Double>) -> CGPoint? { Self.project(point,camera: camera,bounds: bounds) }
    package func ray(at point: CGPoint) -> BlockRay {
        camera.ray(x: Double((point.x-bounds.minX)*2/bounds.width-1),y: Double((point.y-bounds.minY)*2/bounds.height-1))
    }
    package func tangent(of ring: Ring,at angle: Double) -> SIMD2<Double> {
        guard let a = project(ring.plane.point(at: angle-0.01)),let b = project(ring.plane.point(at: angle+0.01)) else { return .zero }
        return SIMD2(Double(b.x-a.x),Double(b.y-a.y))/0.02
    }

    private static func project(_ point: SIMD3<Double>,camera: CameraSnapshot,bounds: CGRect) -> CGPoint? {
        guard let projected = camera.project(point),projected.x.isFinite,projected.y.isFinite else { return nil }
        return CGPoint(x: bounds.minX+(Double(projected.x)+1)*bounds.width/2,y: bounds.minY+(Double(projected.y)+1)*bounds.height/2)
    }
}
