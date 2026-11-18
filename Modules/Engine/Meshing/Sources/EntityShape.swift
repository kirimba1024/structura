import Assets
import Formats
import Foundation
import Voxel
import WorldModel
import simd

package final class EntityShape: Sendable {
    private static let edgePrecision: Float = 4096
    package let origin: SIMD3<Double>
    package let lower: SIMD3<Double>
    package let upper: SIMD3<Double>
    package let faces: [[SIMD3<Float>]]
    package let lines: [SIMD4<Float>]
    package let billboard: EntityPartMotion?
    package let labelAnchor: EntityLabelAnchor?

    package init(
        origin: SIMD3<Double>, lower: SIMD3<Double>, upper: SIMD3<Double>, faces: [[SIMD3<Float>]], lines: [SIMD4<Float>], billboard: EntityPartMotion? = nil,
        labelAnchor: EntityLabelAnchor? = nil
    ) {
        self.origin = origin
        self.lower = lower
        self.upper = upper
        self.faces = faces
        self.lines = lines
        self.billboard = billboard
        self.labelAnchor = labelAnchor
    }

    package static func build(_ entity: WorldEntity, materials: MaterialLibrary, bed: BlockState? = nil) throws -> Self? {
        guard materials.objects != nil else { return nil }
        let point = try EntityTree.block(entity.data)
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials, bed: bed)
        guard !mesh.limitations.contains(MeshApproximation.entity(entity.id)) else { return nil }
        return build(mesh, origin: point.vector, labelAnchor: EntityLabelAnchor(entity, models: materials.objects, origin: point.vector, bed: bed))
    }

    package static func build(_ mesh: SurfaceMesh, origin: SIMD3<Double>, labelAnchor: EntityLabelAnchor? = nil) -> Self? {
        guard !mesh.faces.isEmpty, mesh.faces.count <= SceneObjects.faceLimit else { return nil }
        let faces = mesh.faces.map { Array($0.points) }
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = SIMD3<Float>(repeating: -.infinity)
        var unique = Set<[Int]>()
        var lines: [SIMD4<Float>] = []
        for face in faces {
            for vertex in face {
                lower = min(lower, vertex)
                upper = max(upper, vertex)
            }
            for i in 0..<4 {
                let a = face[i]
                let b = face[(i + 1) % 4]
                let qa = [a.x, a.y, a.z].map { Int(($0 * edgePrecision).rounded()) }
                let qb = [b.x, b.y, b.z].map { Int(($0 * edgePrecision).rounded()) }
                let key = qa.lexicographicallyPrecedes(qb) ? qa + qb : qb + qa
                if unique.insert(key).inserted { lines += [SIMD4(a, 0), SIMD4(b, 0)] }
            }
        }
        return Self(
            origin: origin, lower: origin + SIMD3<Double>(lower), upper: origin + SIMD3<Double>(upper), faces: faces, lines: lines,
            billboard: mesh.faces.first(where: { $0.motion?.billboard != nil })?.motion, labelAnchor: labelAnchor)
    }

    package func facing(_ forward: SIMD3<Float>) -> EntityShape {
        guard let billboard else { return self }
        let transform = EntityMotion.sample(billboard, at: 0, forward: forward)
        let faces = faces.map { $0.map(transform.point) }
        let lines = lines.map { SIMD4(transform.point(SIMD3($0.x, $0.y, $0.z)), $0.w) }
        var lower = SIMD3<Float>(repeating: .infinity)
        var upper = SIMD3<Float>(repeating: -.infinity)
        for face in faces {
            for point in face {
                lower = min(lower, point)
                upper = max(upper, point)
            }
        }
        return EntityShape(
            origin: origin, lower: origin + SIMD3<Double>(lower), upper: origin + SIMD3<Double>(upper), faces: faces, lines: lines, labelAnchor: labelAnchor)
    }

    package func labelPosition(at time: Double = 0, clip: EntityAnimationID = .still, clipTime: Double? = nil) -> SIMD3<Double> {
        labelAnchor?.position(at: time, clip: clip, clipTime: clipTime) ?? SIMD3((lower.x + upper.x) / 2, upper.y, (lower.z + upper.z) / 2)
    }

    package func intersection(origin rayOrigin: SIMD3<Double>, direction: SIMD3<Double>) -> Double? {
        let ray = rayOrigin - origin
        let direction = simd_normalize(direction)
        var nearest = Double.infinity
        for face in faces {
            for indices in [[0, 1, 2], [0, 2, 3]] {
                let a = SIMD3<Double>(face[indices[0]])
                let b = SIMD3<Double>(face[indices[1]])
                let c = SIMD3<Double>(face[indices[2]])
                let edge = b - a
                let other = c - a
                let p = simd_cross(direction, other)
                let determinant = simd_dot(edge, p)
                guard abs(determinant) > 1e-10 else { continue }
                let inverse = 1 / determinant
                let t = ray - a
                let u = simd_dot(t, p) * inverse
                guard u >= -1e-6, u <= 1.000001 else { continue }
                let q = simd_cross(t, edge)
                let v = simd_dot(direction, q) * inverse
                guard v >= -1e-6, u + v <= 1.000001 else { continue }
                let distance = simd_dot(other, q) * inverse
                if distance >= 0 { nearest = min(nearest, distance) }
            }
        }
        return nearest.isFinite ? nearest : nil
    }
}
