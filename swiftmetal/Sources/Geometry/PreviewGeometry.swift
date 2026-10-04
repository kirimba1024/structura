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

    struct Group: Sendable { var edits: [RegionEdit]; var bounds: BlockSelection }

    static func groups(_ edits: [RegionEdit]) throws -> [Group] {
        var groups: [Group] = []
        for edit in edits {
            var group = Group(edits: [edit],bounds: edit.selection),index = 0
            while index < groups.count {
                let other = groups[index].bounds,a = group.bounds
                let touches = a.lower.x <= other.upper.x+1 && a.upper.x+1 >= other.lower.x && a.lower.y <= other.upper.y+1 && a.upper.y+1 >= other.lower.y && a.lower.z <= other.upper.z+1 && a.upper.z+1 >= other.lower.z
                if touches {
                    group.edits += groups.remove(at: index).edits
                    group.bounds = try bounds(group.edits)
                    index = 0
                } else { index += 1 }
            }
            groups.append(group)
        }
        return groups
    }

    static func combined(_ groups: [Group],columns: [ColumnAddress: ChunkColumn],materials: MaterialLibrary) throws -> Self {
        guard let origin = groups.first?.bounds.lower else { throw WorldError.invalid("Empty preview") }
        var vertices: [PreviewVertex] = [],count = 0
        for group in groups {
            let part = try build(group.edits,columns: columns,materials: materials)
            let offset = SIMD3<Float>(part.origin.vector-origin.vector)
            guard vertices.count+part.vertices.count <= 786_432 else { throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown") }
            vertices += part.vertices.map { PreviewVertex(position: $0.position+SIMD4(offset,0),texture: $0.texture,color: $0.color) }
            count += part.changedCells
        }
        return Self(vertices: vertices,origin: origin,changedCells: count)
    }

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
        let placements = try edits.map { try EntityTree.translated($0.clipboard?.entities ?? [],by: $0.selection.lower.vector) }
        for address in bounds.columns {
            guard let column = columns[address] else { throw WorldError.invalid("Preview is waiting for exact source blocks") }
            let changes = try EditPreparation.column(column,view: view,edits: edits,placements: placements)
            try view.apply(changes.pages,forward: true)
            if let entities = changes.entities { view.entities[address] = entities.after }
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
        let difference = try EntityTree.difference(from: before.entities ?? [],to: after.entities ?? [])
        let additions = BlockClipboard(dataVersion: after.dataVersion,size: after.size,palette: after.palette,indices: addedIndices,
            objects: after.objects.filter { addedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.added)
        count += difference.added.count+difference.removed.count
        let removals = BlockClipboard(dataVersion: before.dataVersion,size: before.size,palette: before.palette,indices: removedIndices,
            objects: before.objects.filter { removedIndices[index($0.position)] != BlockClipboard.omitted },entities: difference.removed)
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
