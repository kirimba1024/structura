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

    static func bounds(_ edits: [RegionEdit]) throws -> BlockSelection {
        guard let first = edits.first?.selection else { throw WorldError.invalid("Empty preview") }
        var low = first.lower,high = first.upper
        for edit in edits {
            let a = edit.selection.lower,b = edit.selection.upper
            low = BlockPosition(x: min(low.x,a.x),y: min(low.y,a.y),z: min(low.z,a.z))
            high = BlockPosition(x: max(high.x,b.x),y: max(high.y,b.y),z: max(high.z,b.z))
        }
        let bounds = BlockSelection(low,high)
        try bounds.validateEdit()
        guard bounds.volume <= 131_072 else { throw WorldError.invalid("Large preview: bounds only above 131,072 cells") }
        return bounds
    }

    static func build(_ edits: [RegionEdit],columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary) throws -> Self {
        let bounds = try bounds(edits)
        var view = DocumentView()
        for edit in edits {
            for address in edit.selection.columns {
                guard let column = columns[address] else { throw WorldError.invalid("Preview is waiting for exact source blocks") }
                let changes = try BlockFill.changes(in: column,view: view,edit: edit)
                try view.apply(changes.pages,forward: true)
            }
        }
        let before = try BlockClipboard.capture(bounds,columns: columns)
        let after = try BlockClipboard.capture(bounds,columns: columns.mapValues { view.column($0) })
        var addedIndices = after.indices,removedIndices = before.indices,count = 0
        let oldObjects = Dictionary(uniqueKeysWithValues: before.objects.map { ($0.position,$0) })
        let newObjects = Dictionary(uniqueKeysWithValues: after.objects.map { ($0.position,$0) })
        for i in before.indices.indices {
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
        var entities: [NBT] = []
        for edit in edits {
            let p = edit.selection.lower,delta = SIMD3(Double(p.x-bounds.lower.x),Double(p.y-bounds.lower.y),Double(p.z-bounds.lower.z))
            entities += try EntityTree.translated(edit.clipboard?.entities ?? [],by: delta)
        }
        let additions = BlockClipboard(dataVersion: after.dataVersion,size: after.size,palette: after.palette,indices: addedIndices,
            objects: after.objects.filter { addedIndices[index($0.position)] != BlockClipboard.omitted },entities: entities)
        let removedEntities = try (before.entities ?? []).filter { node in
            let local = try EntityTree.block(node)
            let world = BlockPosition(x: local.x+bounds.lower.x,y: local.y+bounds.lower.y,z: local.z+bounds.lower.z)
            return edits.contains { $0.removeEntities && $0.selection.contains(world) && $0.cells?.contains(world) != false }
        }
        count += entities.count+removedEntities.count
        let removals = BlockClipboard(dataVersion: before.dataVersion,size: before.size,palette: before.palette,indices: removedIndices,
            objects: before.objects.filter { removedIndices[index($0.position)] != BlockClipboard.omitted },entities: removedEntities)
        var vertices: [PreviewVertex] = []
        for (value,erase) in [(additions,false),(removals,true)] {
            let mesh = try SurfaceMesh.build(value,materials: materials)
            guard vertices.count+mesh.faces.count*6 <= 786_432 else { throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown") }
            for face in mesh.faces {
                for i in [0,1,2,0,2,3] {
                    vertices.append(PreviewVertex(position: SIMD4(face.points[i],1),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),erase ? 1 : 0),color: face.color(at: i)))
                }
            }
        }
        return Self(vertices: vertices,origin: bounds.lower,changedCells: count)
    }
}
