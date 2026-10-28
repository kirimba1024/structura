import RenderStyle
import Assets
import WorldModel
import Foundation
import simd

package enum PreviewBlocks {
    package static func build(changed: [BlockPosition],columns: [ColumnAddress:ChunkColumn],origin: BlockPosition,materials: MaterialLibrary,check: @Sendable () throws -> Void) throws -> PreviewGeometry {
        let changed = Set(changed)
        var cutout = columns
        for (address,points) in Dictionary(grouping: changed,by: \.column) {
            try check()
            guard let column = columns[address] else { continue }
            var sections = column.sections
            for (y,selected) in Dictionary(grouping: points,by: \.section) {
                try check()
                guard let page = sections[y] else { continue }
                var palette = page.palette,indices = Array(page.indices)
                let air = palette.firstIndex(where: \.isAir) ?? palette.count
                if air == palette.count { palette.append(.air) }
                for point in selected { indices[point.index] = UInt16(air) }
                sections[y] = SectionPage(y: y,palette: palette,indices: indices)
            }
            cutout[address] = ChunkColumn(
                address: address,dataVersion: column.dataVersion,sections: sections,sourceBytes: column.sourceBytes,fingerprint: column.fingerprint,
                blockEntities: column.blockEntities.filter { !changed.contains($0.position) },biomes: column.biomes,
                generationStatus: column.generationStatus,quarantined: column.quarantined,light: column.light,
                lightIssues: column.lightIssues,motionBlocking: column.motionBlocking
            )
        }
        var cells = changed
        for point in changed {
            try check()
            for y in -1...1 { for z in -1...1 { for x in -1...1 {
                let neighbor = point+SIMD3(x,y,z)
                if !cells.contains(neighbor),(-2048..<2048).contains(neighbor.y),let column = columns[neighbor.column],
                   column.sections[neighbor.section]?.state(neighbor.x & 15,neighbor.y & 15,neighbor.z & 15).isAir == false { cells.insert(neighbor) }
            } } }
        }
        var vertices: [PreviewVertex] = []
        func append(_ face: SurfaceFace,owner: BlockPosition) throws {
            guard vertices.count+6 <= PreviewGeometry.vertexLimit else { throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown") }
            let mode: Float = changed.contains(owner) ? 0 : Float(RenderPreviewCommitted)
            for i in [0,1,2,0,2,3] {
                vertices.append(PreviewVertex(position: SIMD4(face.points[i],face.singleSided ? RenderPreviewSingleSided : RenderPreviewTwoSided),texture: SIMD4(face.uv[i].x,face.uv[i].y,Float(face.texture),mode+Float(face.overlay ? RenderPreviewOverlay : 0)),color: face.color(at: i)))
            }
        }
        for (context,selected,repairing) in [(columns,changed,false),(cutout,cells.subtracting(changed),true)] {
            for address in Set(selected.map(\.column)).sorted() {
                try check()
                guard var column = context[address] else { continue }
                column.entities = []
                let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in context[a].map { (a,$0) } })
                var packet = try TerrainMesher.build(column,neighbors: neighbors,materials: materials,cells: selected,surfaceContext: repairing ? columns : nil,check: check)
                if let objects = materials.objects { packet = try ObjectMesher(library: objects,materials: materials).attach(to: packet,column: column,cells: selected,check: check) }
                let offset = SIMD3<Float>(Float(address.x*16-origin.x),Float(-origin.y),Float(address.z*16-origin.z))
                func owner(_ packed: UInt32) -> BlockPosition {
                    BlockPosition(x: address.x*16+Int(packed & 255),y: Int(packed >> 8 & 65535)-2048,z: address.z*16+Int(packed >> 24))
                }
                for (quads,overlay) in [(packet.opaque+packet.translucent,false),(packet.overlays,true)] {
                    for quad in quads {
                        try check()
                        var face = try SurfaceMesh.unpack(quad,offset: offset,models: materials.models?.quads ?? [])
                        face.overlay = overlay
                        try append(face,owner: owner(quad.position))
                    }
                }
                for object in packet.objects {
                    try check()
                    try append(SurfaceMesh.unpack(object,offset: offset),owner: owner(object.material.w))
                }
            }
        }
        return PreviewGeometry(vertices: vertices,origin: origin,changedCells: 0,replacedBlocks: cells.sorted { ($0.x,$0.y,$0.z) < ($1.x,$1.y,$1.z) })
    }
}
