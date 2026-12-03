import Assets
import Foundation
import RenderStyle
import WorldModel
import simd

package enum PreviewBlocks {
    static let repairRadius = 1

    package static func build(
        changed: [BlockPosition], columns: [ColumnAddress: ChunkColumn], origin: BlockPosition, materials: MaterialLibrary,
        surfaceContext: [ColumnAddress: ChunkColumn]? = nil, repairNeighbors: Bool = true, relit: Set<BlockPosition> = [], removing: Bool = false,
        check: @Sendable () throws -> Void
    ) throws -> PreviewGeometry {
        let changed = Set(changed)
        var cutout = columns
        var cells = changed.union(relit)
        if repairNeighbors {
            for (address, points) in Dictionary(grouping: changed, by: \.column) {
                try check()
                guard let column = columns[address] else { continue }
                var sections = column.sections
                for (y, selected) in Dictionary(grouping: points, by: \.section) {
                    try check()
                    guard let page = sections[y] else { continue }
                    var palette = page.palette
                    var indices = Array(page.indices)
                    let air = palette.firstIndex(where: \.isAir) ?? palette.count
                    if air == palette.count { palette.append(.air) }
                    for point in selected { indices[point.index] = UInt16(air) }
                    sections[y] = SectionPage(y: y, palette: palette, indices: indices)
                }
                cutout[address] = ChunkColumn(
                    address: address, dataVersion: column.dataVersion, sections: sections, sourceBytes: column.sourceBytes, fingerprint: column.fingerprint,
                    blockEntities: column.blockEntities.filter { !changed.contains($0.position) }, biomes: column.biomes,
                    generationStatus: column.generationStatus, quarantined: column.quarantined, light: column.light,
                    lightIssues: column.lightIssues, motionBlocking: column.motionBlocking, localLightIssues: column.localLightIssues,
                    motionBlockingIssue: column.motionBlockingIssue, minimumY: column.minimumY
                )
            }
            let offsets = -repairRadius...repairRadius
            for point in changed {
                try check()
                for y in offsets {
                    for z in offsets {
                        for x in offsets {
                            let neighbor = point + SIMD3(x, y, z)
                            if !cells.contains(neighbor), (-2048..<2048).contains(neighbor.y), let column = columns[neighbor.column],
                                column.sections[neighbor.section]?.state(neighbor.x & 15, neighbor.y & 15, neighbor.z & 15).isAir == false
                            {
                                cells.insert(neighbor)
                            }
                        }
                    }
                }
            }
        }
        var vertices: [PreviewVertex] = []
        var faceOrigins: [SIMD4<Int32>] = []
        var faceOrigin = SIMD4<Int32>.zero
        func append(_ face: SurfaceFace, owner: BlockPosition, light: UInt32? = nil, surface: UInt32 = 0, shape: UInt32 = 0) throws {
            guard vertices.count + 6 <= PreviewGeometry.vertexLimit else {
                throw PreviewGeometryLimit.faces
            }
            let bilinear = light != nil && RenderIsFaceClip(shape) != 0
            if bilinear {
                for i in 0..<4 {
                    let expected = RenderFaceClipLightUV(shape, RenderTerrainCorner(surface, UInt32(i)))
                    guard RenderPreviewClippedLightUV(face.uv[i]) == expected else {
                        throw WorldError.invalid("Clipped preview lighting coordinates do not match the terrain face")
                    }
                }
            }
            let mode = if changed.contains(owner) { removing ? RenderPreviewRemoved : 0 } else { RenderPreviewCommitted }
            let flags = Float(RenderPackPreviewFlags(UInt32(face.previewFlags), light == nil ? 0 : 1, bilinear ? 1 : 0))
            faceOrigins.append(faceOrigin)
            for vertex in 0..<RenderPreviewVertexCount {
                let i = Int(RenderPreviewCorner(vertex))
                let sample = light.map { RenderPreviewVertexLight($0, surface, vertex, bilinear ? 1 : 0) } ?? 0
                let reference = RenderPackPreviewReference(mode | (face.overlay ? RenderPreviewOverlay : 0), 0, sample)
                vertices.append(
                    PreviewVertex(
                        position: SIMD4(face.points[i], flags), texture: SIMD4(face.uv[i].x, face.uv[i].y, Float(face.texture), Float(reference)),
                        color: face.baseColor, shade: face.shade, ambient: face.previewAmbient(at: i)))
            }
        }
        let blocks = RenderBlockCache(materials: materials)
        let groups = repairNeighbors ? [(columns, changed, false), (cutout, cells.subtracting(changed), true)] : [(columns, changed, false)]
        for (context, selected, repairing) in groups {
            for address in Set(selected.map(\.column)).sorted() {
                try check()
                guard var column = context[address] else { continue }
                column.entities = []
                let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { a in context[a].map { (a, $0) } })
                var packet = try TerrainMesher.build(
                    column, neighbors: neighbors, materials: materials, blocks: blocks, cells: selected,
                    surfaceContext: surfaceContext ?? (repairing ? columns : nil),
                    check: check)
                if let objects = materials.objects {
                    packet = try ObjectMesher(library: objects, materials: materials).attach(
                        to: packet, column: column, neighbors: neighbors, cells: selected, check: check)
                }
                faceOrigin = try PreviewGeometry.offset(from: origin, to: BlockPosition(x: address.x * 16, y: 0, z: address.z * 16))
                func owner(_ packed: UInt32) -> BlockPosition {
                    BlockPosition(x: address.x * 16 + Int(packed & 255), y: Int(packed >> 8 & 65535) - 2048, z: address.z * 16 + Int(packed >> 24))
                }
                for (quads, overlay) in [(packet.opaque + packet.translucent, false), (packet.overlays, true)] {
                    for quad in quads {
                        try check()
                        var face = try SurfaceMesh.unpack(quad, offset: .zero, models: materials.models?.quads ?? [])
                        face.overlay = overlay
                        try append(face, owner: owner(quad.position), light: quad.savedLight, surface: quad.surface, shape: quad.shape)
                    }
                }
                for object in packet.objects {
                    try check()
                    let light: UInt32? = object.material.z & RenderObjectSavedLight != 0 ? RenderUniformCornerLight(object.material.x >> 24) : nil
                    try append(SurfaceMesh.unpack(object, offset: .zero), owner: owner(object.material.w), light: light)
                }
            }
        }
        return PreviewGeometry(
            vertices: vertices, origin: origin, changedCells: 0, faceOrigins: faceOrigins,
            replacedBlocks: cells.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) })
    }
}
