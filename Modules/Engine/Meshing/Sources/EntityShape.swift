import Assets
import Formats
import Foundation
import Voxel
import WorldModel
import simd

package final class EntityShape: Sendable {
    package let origin: SIMD3<Double>
    package let lower: SIMD3<Double>
    package let upper: SIMD3<Double>
    package let labelAnchor: EntityLabelAnchor?
    private let surface: [SurfaceFace]
    private let outlineRange: Range<Int>
    private let unposed: EntityShape?
    package let hasBillboards: Bool
    package var faces: [[SIMD3<Float>]] { surface.map { Array($0.points) } }
    package var outlineSource: EntityShape { unposed ?? self }
    package var outlineFaces: ArraySlice<SurfaceFace> { surface[outlineRange] }

    private init(
        origin: SIMD3<Double>, lower: SIMD3<Double>, upper: SIMD3<Double>, surface: [SurfaceFace], outlineRange: Range<Int>,
        labelAnchor: EntityLabelAnchor?, unposed: EntityShape? = nil
    ) {
        self.origin = origin
        self.lower = lower
        self.upper = upper
        self.surface = surface
        self.outlineRange = outlineRange
        self.unposed = unposed
        self.labelAnchor = labelAnchor
        hasBillboards = surface.contains { $0.billboard != nil }
    }

    package convenience init(origin: SIMD3<Double>, lower: SIMD3<Double>, upper: SIMD3<Double>, faces: [[SIMD3<Float>]]) {
        let surface = faces.map { SurfaceFace(points: $0, uv: Array(repeating: .zero, count: 4), texture: -1, color: SIMD4(repeating: 1)) }
        self.init(origin: origin, lower: lower, upper: upper, surface: surface, outlineRange: surface.indices, labelAnchor: nil)
    }

    package static func build(_ entity: WorldEntity, materials: MaterialLibrary, bed: BlockState? = nil) throws -> Self? {
        guard materials.objects != nil else { return nil }
        let point = try EntityTree.block(entity.data)
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials, bed: bed)
        guard !mesh.limitations.contains(MeshApproximation.entity(entity.id)) else { return nil }
        return build(
            mesh, origin: point.vector, labelAnchor: EntityLabelAnchor(entity, models: materials.objects, origin: point.vector, bed: bed),
            outlineRange: try mesh.faces(of: entity))
    }

    package static func build(
        _ mesh: SurfaceMesh, origin: SIMD3<Double>, labelAnchor: EntityLabelAnchor? = nil, outlineRange: Range<Int>? = nil
    ) -> Self? {
        guard mesh.faces.count <= SceneObjects.faceLimit, let bounds = mesh.bounds else { return nil }
        return Self(
            origin: origin, lower: origin + SIMD3<Double>(bounds.lower), upper: origin + SIMD3<Double>(bounds.upper),
            surface: mesh.faces, outlineRange: outlineRange ?? mesh.faces.indices, labelAnchor: labelAnchor)
    }

    package func facing(_ forward: SIMD3<Float>) -> EntityShape {
        guard hasBillboards else { return self }
        var transforms: [EntityBillboard: EntityPartTransform] = [:]
        let posed = surface.map { face -> SurfaceFace in
            guard let billboard = face.billboard else { return face }
            let transform = transforms[billboard] ?? billboard.transform(toward: forward)
            transforms[billboard] = transform
            var result = face
            result.points = Corners(face.points.map(transform.point))
            result.billboard = nil
            return result
        }
        guard let bounds = SurfaceMesh(faces: posed, limitations: []).bounds else { return self }
        return EntityShape(
            origin: origin, lower: origin + SIMD3<Double>(bounds.lower), upper: origin + SIMD3<Double>(bounds.upper),
            surface: posed, outlineRange: outlineRange, labelAnchor: labelAnchor, unposed: outlineSource)
    }

    package func translated(by offset: SIMD3<Double>) -> EntityShape {
        EntityShape(
            origin: origin + offset, lower: lower + offset, upper: upper + offset, surface: surface, outlineRange: outlineRange,
            labelAnchor: labelAnchor.map { EntityLabelAnchor(position: $0.position + offset) }, unposed: outlineSource)
    }

    package func labelPosition() -> SIMD3<Double> {
        labelAnchor?.position ?? SIMD3((lower.x + upper.x) / 2, upper.y, (lower.z + upper.z) / 2)
    }

    package func intersection(origin rayOrigin: SIMD3<Double>, direction: SIMD3<Double>) -> Double? {
        let ray = rayOrigin - origin
        let direction = simd_normalize(direction)
        var nearest = Double.infinity
        for face in surface {
            for indices in [[0, 1, 2], [0, 2, 3]] {
                let a = SIMD3<Double>(face.points[indices[0]])
                let b = SIMD3<Double>(face.points[indices[1]])
                let c = SIMD3<Double>(face.points[indices[2]])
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
