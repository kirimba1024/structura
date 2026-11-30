import AppKit
import Editing
import Meshing
import PixelUI
import Rendering
import Voxel
import WorldModel
import simd

package enum SceneControlLayout {
    package static func frame(size: CGSize, preferred: [CGPoint], in area: CGRect, excluding: [CGRect]) -> CGRect? {
        guard area.origin.x.isFinite, area.origin.y.isFinite, area.width.isFinite, area.height.isFinite,
            size.width > 0, size.height > 0, area.width >= size.width, area.height >= size.height
        else { return nil }
        func fitted(_ point: CGPoint) -> CGRect {
            CGRect(
                x: max(area.minX, min(area.maxX - size.width, point.x)), y: max(area.minY, min(area.maxY - size.height, point.y)),
                width: size.width, height: size.height)
        }
        func available(_ rect: CGRect) -> Bool { !excluding.contains { rect.intersects($0) } }
        let adjacent = preferred.map(fitted)
        if let rect = adjacent.first(where: available) { return rect }
        var candidates = [
            fitted(area.origin), fitted(CGPoint(x: area.maxX, y: area.minY)),
            fitted(CGPoint(x: area.minX, y: area.maxY)), fitted(CGPoint(x: area.maxX, y: area.maxY)),
        ]
        for obstacle in excluding {
            for rect in adjacent {
                candidates.append(fitted(CGPoint(x: rect.minX, y: obstacle.maxY + 4)))
                candidates.append(fitted(CGPoint(x: rect.minX, y: obstacle.minY - size.height - 4)))
                candidates.append(fitted(CGPoint(x: obstacle.maxX + 4, y: rect.minY)))
                candidates.append(fitted(CGPoint(x: obstacle.minX - size.width - 4, y: rect.minY)))
            }
        }
        let origin = adjacent.first?.origin ?? area.origin
        func distance(_ rect: CGRect) -> CGFloat {
            let x = rect.minX - origin.x
            let y = rect.minY - origin.y
            return x * x + y * y
        }
        return candidates.filter(available).min { distance($0) < distance($1) }
    }
}

package enum GizmoMetrics {
    package static let arrowLength: CGFloat = 80
    package static let arrowHeadLength: CGFloat = 14
    package static let arrowHeadWidth: CGFloat = 11
    package static let shaftWidth: CGFloat = 3
    package static let outlineWidth: CGFloat = 1.25
    package static let hitRadius = arrowHeadWidth / 2 + Appearance.grid
    package static let expansionRadius: CGFloat = 7
    package static let expansionGap = expansionRadius + Appearance.grid
    package static let expansionOffsets = 1...3
    package static let margin = Appearance.grid * 3
    package static let cell = Appearance.controlHeight
    package static let headSize = CGSize(width: cell, height: cell)
    package static let headDegreesPerPoint = 0.5
}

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
        package init(
            axis: Int, label: String, continuous: Bool, plane: RotationPlane, points: [CGPoint], rear: [Bool], grabberAngle: Double, grabber: CGPoint,
            value: Double = 0
        ) {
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
        package let anchor: CGPoint
        package let point: CGPoint
        package let pitchSign: Double
        package var rect: CGRect {
            CGRect(
                x: point.x - GizmoMetrics.headSize.width / 2, y: point.y - GizmoMetrics.headSize.height / 2, width: GizmoMetrics.headSize.width,
                height: GizmoMetrics.headSize.height)
        }
    }
    package let look: Look?

    package init?(
        camera: CameraSnapshot, bounds: CGRect, center: SIMD3<Double>, extent: Double, pose: EntityPose?, pitch: Bool, axes: Set<BlockAxis> = BlockAxis.all,
        head: EntityHeadPose.Guide? = nil, discrete: Bool = false, controlBounds: CGRect? = nil
    ) {
        self.camera = camera
        self.bounds = bounds
        self.center = center
        let controls = controlBounds ?? bounds
        guard !controls.isNull, !controls.isInfinite, controls.width > GizmoMetrics.margin * 2, controls.height > GizmoMetrics.margin * 2,
            bounds.width > 1, bounds.height > 1, let projected = Self.project(center, camera: camera, bounds: bounds),
            bounds.insetBy(dx: -120, dy: -120).contains(projected)
        else { return nil }
        let depth = Double(simd_dot(SIMD3<Float>(center - camera.position), camera.forward))
        let units =
            camera.orthographicSpan.map { Double($0) / bounds.height }
            ?? depth * Double(CameraSnapshot.tangent) * 2 / bounds.height
        guard units.isFinite, units > 0 else { return nil }
        radius = max(80, min(150, extent / units + 24)) * units
        var planes: [(Int, String, SIMD3<Double>, SIMD3<Double>, Double)] = []
        if let pose, !discrete {
            planes.append((1, "Facing", SIMD3(1, 0, 0), SIMD3(0, 0, 1), pose.yaw * Double.pi / 180 + Double.pi / 2))
        } else {
            planes = [
                (0, "X", SIMD3(0, 1, 0), SIMD3(0, 0, 1), Double.pi / 4),
                (1, "Y", SIMD3(1, 0, 0), SIMD3(0, 0, 1), -Double.pi / 6),
                (2, "Z", SIMD3(1, 0, 0), SIMD3(0, 1, 0), Double.pi * 3 / 4),
            ]
        }
        planes.removeAll { !axes.contains(BlockAxis.allCases[$0.0]) }
        let radius = radius
        rings = planes.compactMap { axis, label, u, v, angle in
            let ringCenter = pose?.position ?? center
            let plane = RotationPlane(center: ringCenter, u: u, v: v, radius: radius)
            let vertices = (0...120).map { plane.point(at: Double($0) * Double.pi / 60) }
            let points = vertices.compactMap { Self.project($0, camera: camera, bounds: bounds) }
            guard points.count == vertices.count, let grabber = Self.project(plane.point(at: angle), camera: camera, bounds: bounds) else { return nil }
            let rear = vertices.map { simd_dot($0 - ringCenter, SIMD3<Double>(camera.forward)) > 0 }
            let value = pose.map { atan2(sin($0.yaw * Double.pi / 180), cos($0.yaw * Double.pi / 180)) * 180 / Double.pi } ?? 0
            return Ring(
                axis: axis, label: label, continuous: pose != nil && !discrete, plane: plane, points: points, rear: rear, grabberAngle: angle, grabber: grabber,
                value: value)
        }
        if let pose, pitch, !discrete {
            let origin = head?.origin ?? pose.position + SIMD3(0, 0.6, 0)
            let area = controls.insetBy(dx: GizmoMetrics.margin, dy: GizmoMetrics.margin)
            let size = GizmoMetrics.headSize
            if area.width >= size.width, area.height >= size.height, let anchor = Self.project(origin, camera: camera, bounds: bounds) {
                var y = anchor.y
                var pitchSign = -1.0
                if let head, simd_length_squared(head.forward) > 0, simd_length_squared(head.positivePitch) > 0 {
                    let tip = origin + simd_normalize(head.forward) * (Double(size.height) * 1.5 * units)
                    if let projectedTip = Self.project(tip, camera: camera, bounds: bounds) {
                        y = projectedTip.y
                        let next = tip + simd_normalize(head.positivePitch) * units
                        if let projectedNext = Self.project(next, camera: camera, bounds: bounds), abs(projectedNext.y - y) > 0.01 {
                            pitchSign = projectedNext.y > y ? 1 : -1
                        }
                    }
                }
                let reach = GizmoMetrics.arrowLength + GizmoMetrics.expansionGap * CGFloat(GizmoMetrics.expansionOffsets.upperBound)
                let clearance = reach + GizmoMetrics.expansionRadius + GizmoMetrics.margin + size.width / 2
                let right = max(anchor.x + size.width, projected.x + clearance)
                let left = min(anchor.x - size.width, projected.x - clearance)
                let x = right + size.width / 2 <= area.maxX ? right : left
                let point = CGPoint(
                    x: max(area.minX + size.width / 2, min(area.maxX - size.width / 2, x)),
                    y: max(area.minY + size.height / 2, min(area.maxY - size.height / 2, y)))
                look = Look(anchor: anchor, point: point, pitchSign: pitchSign)
            } else {
                look = nil
            }
        } else {
            look = nil
        }
    }

    package func project(_ point: SIMD3<Double>) -> CGPoint? { Self.project(point, camera: camera, bounds: bounds) }
    package func ray(at point: CGPoint) -> BlockRay {
        camera.ray(x: Double((point.x - bounds.minX) * 2 / bounds.width - 1), y: Double((point.y - bounds.minY) * 2 / bounds.height - 1))
    }
    package func tangent(of ring: Ring, at angle: Double) -> SIMD2<Double> {
        guard let a = project(ring.plane.point(at: angle - 0.01)), let b = project(ring.plane.point(at: angle + 0.01)) else { return .zero }
        return SIMD2(Double(b.x - a.x), Double(b.y - a.y)) / 0.02
    }

    package func translation(axis: Int, origin: SIMD3<Double>, displacement: CGPoint) -> Double? {
        guard let center = project(origin) else { return nil }
        let start = ray(at: center)
        let end = ray(at: CGPoint(x: center.x + displacement.x, y: center.y + displacement.y))
        guard ConstraintDrag.visible(axis: axis, facing: start.direction, previous: true),
            let drag = ConstraintDrag(
                anchor: origin, axes: [axis], facing: -SIMD3<Double>(camera.forward), rayOrigin: start.origin, rayDirection: start.direction)
        else { return nil }
        return drag.offset(origin: end.origin, direction: end.direction)?[axis]
    }

    private static func project(_ point: SIMD3<Double>, camera: CameraSnapshot, bounds: CGRect) -> CGPoint? {
        guard let projected = camera.project(point), projected.x.isFinite, projected.y.isFinite else { return nil }
        return CGPoint(x: bounds.minX + (Double(projected.x) + 1) * bounds.width / 2, y: bounds.minY + (Double(projected.y) + 1) * bounds.height / 2)
    }
}
