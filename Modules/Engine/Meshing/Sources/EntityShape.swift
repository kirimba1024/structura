import Voxel
import Formats
import Assets
import WorldModel
import Foundation
import simd

package final class EntityShape: Sendable {
    private static let edgePrecision: Float = 4096
    package let origin: SIMD3<Double>
    package let lower: SIMD3<Double>
    package let upper: SIMD3<Double>
    package let faces: [[SIMD3<Float>]]
    package let lines: [SIMD4<Float>]

    package init(origin: SIMD3<Double>,lower: SIMD3<Double>,upper: SIMD3<Double>,faces: [[SIMD3<Float>]],lines: [SIMD4<Float>]) {
        self.origin = origin; self.lower = lower; self.upper = upper
        self.faces = faces; self.lines = lines
    }

    package static func build(_ entity: WorldEntity,materials: MaterialLibrary,bed: BlockState? = nil) throws -> Self? {
        guard materials.objects != nil else { return nil }
        let point = try EntityTree.block(entity.data)
        let mesh = try SurfaceMesh.build(entity: entity,materials: materials,bed: bed)
        guard !mesh.limitations.contains(MeshApproximation.entity(entity.id)) else { return nil }
        return build(mesh,origin: point.vector)
    }

    package static func build(_ mesh: SurfaceMesh,origin: SIMD3<Double>) -> Self? {
        guard !mesh.faces.isEmpty,mesh.faces.count <= SceneObjects.faceLimit else { return nil }
        let faces = mesh.faces.map { Array($0.points) }
        var lower = SIMD3<Float>(repeating: .infinity),upper = SIMD3<Float>(repeating: -.infinity)
        var unique = Set<[Int]>(),lines: [SIMD4<Float>] = []
        for face in faces {
            for vertex in face { lower = min(lower,vertex); upper = max(upper,vertex) }
            for i in 0..<4 {
                let a = face[i],b = face[(i+1)%4]
                let qa = [a.x,a.y,a.z].map { Int(($0*edgePrecision).rounded()) }
                let qb = [b.x,b.y,b.z].map { Int(($0*edgePrecision).rounded()) }
                let key = qa.lexicographicallyPrecedes(qb) ? qa+qb : qb+qa
                if unique.insert(key).inserted { lines += [SIMD4(a,0),SIMD4(b,0)] }
            }
        }
        return Self(origin: origin,lower: origin+SIMD3<Double>(lower),upper: origin+SIMD3<Double>(upper),faces: faces,lines: lines)
    }

    package func intersection(origin rayOrigin: SIMD3<Double>,direction: SIMD3<Double>) -> Double? {
        let ray = rayOrigin-origin,direction = simd_normalize(direction)
        var nearest = Double.infinity
        for face in faces {
            for indices in [[0,1,2],[0,2,3]] {
                let a = SIMD3<Double>(face[indices[0]]),b = SIMD3<Double>(face[indices[1]]),c = SIMD3<Double>(face[indices[2]])
                let edge = b-a,other = c-a,p = simd_cross(direction,other),determinant = simd_dot(edge,p)
                guard abs(determinant) > 1e-10 else { continue }
                let inverse = 1/determinant,t = ray-a,u = simd_dot(t,p)*inverse
                guard u >= -1e-6,u <= 1.000001 else { continue }
                let q = simd_cross(t,edge),v = simd_dot(direction,q)*inverse
                guard v >= -1e-6,u+v <= 1.000001 else { continue }
                let distance = simd_dot(other,q)*inverse
                if distance >= 0 { nearest = min(nearest,distance) }
            }
        }
        return nearest.isFinite ? nearest : nil
    }
}
