import Foundation
import simd

struct EntityShape: Sendable {
    let origin: SIMD3<Double>
    let lower: SIMD3<Double>
    let upper: SIMD3<Double>
    let faces: [[SIMD3<Float>]]
    let lines: [SIMD4<Float>]

    static func build(_ entity: WorldEntity,materials: MaterialLibrary) throws -> Self? {
        guard let library = materials.objects,let point = try? EntityTree.block(entity.data) else { return nil }
        let column = ChunkColumn(address: point.column,dataVersion: 3955,sections: [:],sourceBytes: 0,fingerprint: 0,entities: [entity])
        let packet = try ObjectMesher(library: library,materials: materials).attach(to: TerrainPacket(address: point.column,opaque: [],translucent: [],minimumY: 0,maximumY: 0,sourceFingerprint: 0,approximateStates: []),column: column)
        guard !packet.approximateStates.contains("Entity: "+entity.id),!packet.objects.isEmpty,packet.objects.count <= 4096 else { return nil }
        let origin = SIMD3(Double(point.column.x*16),0,Double(point.column.z*16))
        let faces = packet.objects.map { $0.points.map { SIMD3($0.x,$0.y,$0.z) } }
        var lower = SIMD3<Float>(repeating: .infinity),upper = SIMD3<Float>(repeating: -.infinity)
        var unique = Set<[Int]>(),lines: [SIMD4<Float>] = []
        for face in faces {
            for vertex in face { lower = min(lower,vertex); upper = max(upper,vertex) }
            for i in 0..<4 {
                let a = face[i],b = face[(i+1)%4]
                let qa = [a.x,a.y,a.z].map { Int(($0*4096).rounded()) }
                let qb = [b.x,b.y,b.z].map { Int(($0*4096).rounded()) }
                let key = qa.lexicographicallyPrecedes(qb) ? qa+qb : qb+qa
                if unique.insert(key).inserted { lines += [SIMD4(a,0),SIMD4(b,0)] }
            }
        }
        return Self(origin: origin,lower: origin+SIMD3<Double>(lower),upper: origin+SIMD3<Double>(upper),faces: faces,lines: lines)
    }

    func intersection(origin rayOrigin: SIMD3<Double>,direction: SIMD3<Double>) -> Double? {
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
