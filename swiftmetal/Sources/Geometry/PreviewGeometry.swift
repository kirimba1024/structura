import Foundation
import simd

struct PreviewVertex: Sendable {
    let position: SIMD4<Float>
    let texture: SIMD4<Float>
    let color: SIMD4<Float>
}

struct PreviewGeometry: Sendable {
    let vertices: [PreviewVertex]
    let origin: BlockPosition
    let changedCells: Int
    var replacedEntities: Set<Data> = []
    private static let vertexLimit = 786_432

    struct Builder {
        let origin: BlockPosition
        private var vertices: [PreviewVertex] = []
        private var changedCells = 0
        private var replacedEntities = Set<Data>()

        init(origin: BlockPosition) { self.origin = origin }

        mutating func append(_ part: PreviewGeometry) throws {
            let offset = SIMD3<Float>(part.origin.vector-origin.vector)
            guard vertices.count+part.vertices.count <= PreviewGeometry.vertexLimit else {
                throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown")
            }
            vertices += part.vertices.map {
                PreviewVertex(position: $0.position+SIMD4(offset,0),texture: $0.texture,color: $0.color)
            }
            changedCells += part.changedCells
            replacedEntities.formUnion(part.replacedEntities)
        }

        var geometry: PreviewGeometry {
            PreviewGeometry(vertices: vertices,origin: origin,changedCells: changedCells,replacedEntities: replacedEntities)
        }
    }

    static func build(before: BlockClipboard,after: BlockClipboard,origin: BlockPosition,materials: MaterialLibrary,check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        var addedIndices = after.indices,removedIndices = before.indices,count = 0
        let oldObjects = Dictionary(uniqueKeysWithValues: before.objects.map { ($0.position,$0) })
        let newObjects = Dictionary(uniqueKeysWithValues: after.objects.map { ($0.position,$0) })
        for i in before.indices.indices {
            if i & 4095 == 0 { try check() }
            let p = BlockPosition(x: i%before.size.x,y: i/(before.size.x*before.size.z),z: i/before.size.x%before.size.z)
            let old = before.state(p),new = after.state(p)
            if old == new,oldObjects[p] == newObjects[p] {
                addedIndices[i] = BlockClipboard.omitted; removedIndices[i] = BlockClipboard.omitted; continue
            }
            count += 1
            if new?.isAir != false { addedIndices[i] = BlockClipboard.omitted }
            else { removedIndices[i] = BlockClipboard.omitted }
        }
        func index(_ p: BlockPosition) -> Int { p.x+p.z*before.size.x+p.y*before.size.x*before.size.z }
        let difference = try EntityTree.difference(from: EntityTree.renderNodes(before.entities ?? []),to: EntityTree.renderNodes(after.entities ?? []))
        let additions = BlockClipboard(dataVersion: after.dataVersion,size: after.size,palette: after.palette,indices: addedIndices,
            objects: after.objects.filter { addedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.added)
        count += difference.added.count+difference.removed.count
        let removals = BlockClipboard(dataVersion: before.dataVersion,size: before.size,palette: before.palette,indices: removedIndices,
            objects: before.objects.filter { removedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.removed)
        var vertices: [PreviewVertex] = []
        for (value,erase) in [(additions,false),(removals,true)] {
            let mesh = try SurfaceMesh.build(value,materials: materials,check: check)
            guard vertices.count+mesh.faces.count*6 <= vertexLimit else { throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown") }
            for face in mesh.faces {
                try check()
                for i in [0,1,2,0,2,3] {
                    vertices.append(PreviewVertex(position: SIMD4(face.points[i],1),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),erase ? 1 : 0),color: face.color(at: i)))
                }
            }
        }
        return Self(vertices: vertices,origin: origin,changedCells: count)
    }
}
