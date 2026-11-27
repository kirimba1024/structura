import Assets
import Formats
import Foundation
import RenderStyle
import Voxel
import WorldModel
import simd

package struct PreviewVertex: Sendable {
    package let pointShade: SIMD4<Float>
    package let uv: SIMD2<Float>
    package let style: UInt32
    package let reference: UInt32
    package let color: SIMD4<Float>
    package var position: SIMD4<Float> {
        SIMD4(pointShade.x, pointShade.y, pointShade.z, pointShade.w.isFinite ? Float(RenderPreviewVertexFlags(style, reference)) : .nan)
    }
    package var texture: SIMD4<Float> { SIMD4(uv.x, uv.y, Float(RenderPreviewTexture(style)), Float(reference & RenderPreviewIntegerLimit)) }
    package var shade: Float { pointShade.w }
    package var ambient: UInt32 { style >> RenderPreviewAOShift }
    package init(position: SIMD4<Float>, texture: SIMD4<Float>, color: SIMD4<Float>, shade: Float = 1, ambient: UInt32 = 0) {
        let flags = UInt32(exactly: position.w)
        let layer = Int(exactly: texture.z)
        let value = UInt32(exactly: texture.w)
        let valid =
            flags.map { $0 & ~0x00ff_1fff == 0 } == true && layer.map { (-1...65535).contains($0) } == true
            && value.map { $0 <= RenderPreviewIntegerLimit } == true && ambient <= 3 && shade.isFinite
        pointShade = SIMD4(position.x, position.y, position.z, valid ? shade : .nan)
        uv = SIMD2(texture.x, texture.y)
        style = RenderPreviewPackedStyle(UInt32(truncatingIfNeeded: layer ?? 0), flags ?? 0, ambient)
        reference = RenderPreviewPackedReference(value ?? 0, flags ?? 0)
        self.color = color
    }
}

package struct PreviewGeometry: Sendable {
    package struct SourceMask: Sendable {
        package let origin: BlockPosition
        package let blocks: [BlockPosition]
        package init(origin: BlockPosition, blocks: [BlockPosition]) {
            self.origin = origin
            self.blocks = blocks
        }
    }
    package let vertices: [PreviewVertex]
    package let origin: BlockPosition
    package let changedCells: Int
    package var replacedBlocks: [BlockPosition] = []
    package var replacedEntities: Set<Data> = []
    package var effects: [EntityEffect] = []
    package var remeshColumns: Set<ColumnAddress> = []
    package var sourceMask: SourceMask?
    package var motions: [EntityPartMotion] = []
    package func destinationOnly(check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        var displayed: [PreviewVertex] = []
        for (index, vertex) in vertices.enumerated() {
            if index & 4095 == 0 { try check() }
            if RenderPreviewMode(UInt32(vertex.texture.w)) != RenderPreviewRemoved { displayed.append(vertex) }
        }
        var result = Self(
            vertices: displayed, origin: origin, changedCells: changedCells,
            replacedBlocks: replacedBlocks, replacedEntities: replacedEntities, effects: effects, remeshColumns: remeshColumns)
        result.sourceMask = sourceMask
        result.motions = motions
        return result
    }
    package static let faceLimit = 131_072
    package static let vertexLimit = faceLimit * 6

    static func displayMotion(_ motion: EntityPartMotion?, into motions: inout [EntityPartMotion]) throws -> UInt32 {
        guard let motion, motion.billboard != nil else { return 0 }
        if let index = motions.firstIndex(of: motion) { return UInt32(index + 1) }
        guard motions.count < Int(RenderMotionLimit) else { throw WorldError.invalid("Preview exceeds its display transform budget") }
        motions.append(motion)
        return UInt32(motions.count)
    }

    package static func placement(
        _ value: BlockClipboard, at origin: BlockPosition, removing source: BlockClipboard? = nil,
        from sourceOrigin: BlockPosition? = nil, materials: MaterialLibrary, context: [ColumnAddress: ChunkColumn]? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        guard value.indices.count <= faceLimit else { throw WorldError.invalid("Large rotation preview: bounds only above 131,072 cells") }
        var geometry: Self
        if let context {
            geometry = try placementBody(value, at: origin, materials: materials, context: context, check: check)
        } else {
            let empty = BlockClipboard(
                dataVersion: value.dataVersion, size: value.size, palette: [.air], indices: [UInt32](repeating: 0, count: value.indices.count), objects: [])
            geometry = try build(before: empty, after: value, origin: origin, materials: materials, repairNeighbors: false, check: check)
                .destinationOnly(check: check)
        }
        if let source, let sourceOrigin {
            for index in source.indices.indices {
                if index & 4095 == 0 { try check() }
                let point = BlockPosition(x: index % source.size.x, y: index / (source.size.x * source.size.z), z: index / source.size.x % source.size.z)
                if let state = source.state(point), !state.isAir, !state.isOmitted {
                    geometry.replacedBlocks.append(point + SIMD3(sourceOrigin.x, sourceOrigin.y, sourceOrigin.z))
                }
            }
            let entities = try EntityTree.renderEntities(
                EntityTree.translated(source.entities ?? [], by: sourceOrigin.vector, dataVersion: source.dataVersion, scope: source.anchorScope))
            geometry.replacedEntities.formUnion(try entities.map(EntityTree.renderKey))
        }
        return geometry
    }

    private static func placementBody(
        _ value: BlockClipboard, at origin: BlockPosition, materials: MaterialLibrary, context: [ColumnAddress: ChunkColumn],
        check: @Sendable () throws -> Void
    ) throws -> Self {
        var columns = try ClipboardColumns.build(value, at: origin)
        for (address, column) in columns {
            try check()
            let source = context[address]
            columns[address] = ChunkColumn(
                address: address, dataVersion: column.dataVersion, sections: column.sections, sourceBytes: 0, fingerprint: 0,
                entities: column.entities, blockEntities: column.blockEntities, biomes: source?.biomes ?? column.biomes,
                light: source?.light, lightIssues: source?.lightIssues ?? [], localLightIssues: source?.localLightIssues)
        }
        let occupied = Set(columns.keys)
        let neighbors = Set(occupied.flatMap(\.neighbors)).subtracting(occupied)
        for address in neighbors {
            try check()
            guard let source = context[address] else { continue }
            columns[address] = ChunkColumn(
                address: address, dataVersion: source.dataVersion, sections: [:], sourceBytes: 0, fingerprint: 0,
                biomes: source.biomes, light: source.light, lightIssues: source.lightIssues, localLightIssues: source.localLightIssues)
        }
        var cells: [BlockPosition] = []
        for index in value.indices.indices {
            if index & 4095 == 0 { try check() }
            let point = BlockPosition(x: index % value.size.x, y: index / (value.size.x * value.size.z), z: index / value.size.x % value.size.z)
            if let state = value.state(point), !state.isAir, !state.isOmitted { cells.append(point + SIMD3(origin.x, origin.y, origin.z)) }
        }
        var builder = Builder(origin: origin)
        try builder.append(
            PreviewBlocks.build(
                changed: cells, columns: columns, origin: origin, materials: materials, surfaceContext: context, repairNeighbors: false, check: check),
            check: check)
        for address in columns.keys.sorted() {
            for entity in columns[address]?.entities ?? [] {
                try check()
                try builder.append(
                    EntityPreview.build(before: entity, after: entity, materials: materials, columns: context, check: check).geometry, check: check)
            }
        }
        return try builder.geometry(check: check)
    }

    package struct Builder {
        package let origin: BlockPosition
        private var vertices: [PreviewVertex] = []
        private var changedCells = 0
        package private(set) var replacedBlocks: [BlockPosition] = []
        private var replacedEntities = Set<Data>()
        private var effects: [EntityEffect] = []
        private var remeshColumns = Set<ColumnAddress>()
        private var motions: [EntityPartMotion] = []

        package init(origin: BlockPosition) { self.origin = origin }

        package mutating func append(_ part: PreviewGeometry, check: @Sendable () throws -> Void = {}) throws {
            try check()
            guard part.vertices.count % Int(RenderPreviewVertexCount) == 0 else { throw WorldError.invalid("Invalid preview faces") }
            let offset = SIMD3<Float>(part.origin.vector - origin.vector)
            guard motions.count + part.motions.count <= Int(RenderMotionLimit) else { throw WorldError.invalid("Preview exceeds its display transform budget") }
            let firstMotion = UInt32(motions.count)
            guard vertices.count + part.vertices.count <= PreviewGeometry.vertexLimit else {
                throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown")
            }
            motions += part.motions.map { $0.translated(offset) }
            for (index, vertex) in part.vertices.enumerated() {
                if index & 4095 == 0 { try check() }
                var texture = vertex.texture
                let reference = UInt32(texture.w)
                let motion = RenderPreviewMotion(reference)
                texture.w = Float(
                    RenderPackPreviewReference(RenderPreviewMetadata(reference), motion == 0 ? 0 : firstMotion + motion, RenderPreviewLightSample(reference)))
                vertices.append(
                    PreviewVertex(
                        position: vertex.position + SIMD4(offset, 0), texture: texture, color: vertex.color, shade: vertex.shade, ambient: vertex.ambient))
            }
            replacedBlocks += part.replacedBlocks
            replacedBlocks += part.sourceMask?.blocks ?? []
            changedCells += part.changedCells
            replacedEntities.formUnion(part.replacedEntities)
            effects += part.effects.prefix(max(0, EntityEffect.frameLimit - effects.count))
            remeshColumns.formUnion(part.remeshColumns)
        }

        package func geometry(check: @Sendable () throws -> Void = {}) throws -> PreviewGeometry {
            try check()
            var cells = Set<BlockPosition>()
            cells.reserveCapacity(replacedBlocks.count)
            for (index, point) in replacedBlocks.enumerated() {
                if index & 4095 == 0 { try check() }
                cells.insert(point)
            }
            var comparisons = 0
            let sorted = try cells.sorted {
                if comparisons & 4095 == 0 { try check() }
                comparisons += 1
                return ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z)
            }
            return PreviewGeometry(
                vertices: vertices, origin: origin, changedCells: changedCells,
                replacedBlocks: sorted, replacedEntities: replacedEntities, effects: effects,
                remeshColumns: remeshColumns, motions: motions)
        }
    }

    package static func build(
        before: BlockClipboard, after: BlockClipboard, origin: BlockPosition, materials: MaterialLibrary, context: [ColumnAddress: ChunkColumn]? = nil,
        sourceContext: [ColumnAddress: ChunkColumn]? = nil,
        repairNeighbors: Bool = true, showsRemovals: Bool = true, check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        try before.validate()
        try after.validate()
        guard before.size == after.size else { throw WorldError.invalid("Preview structures must have matching dimensions") }
        var addedIndices = after.indices
        var removedIndices = before.indices
        var count = 0
        var replaced: [BlockPosition] = []
        let oldObjects = Dictionary(uniqueKeysWithValues: before.objects.map { ($0.position, $0) })
        let newObjects = Dictionary(uniqueKeysWithValues: after.objects.map { ($0.position, $0) })
        for i in before.indices.indices {
            if i & 4095 == 0 { try check() }
            let p = BlockPosition(x: i % before.size.x, y: i / (before.size.x * before.size.z), z: i / before.size.x % before.size.z)
            let old = before.state(p)
            let new = after.state(p)
            if old == new, oldObjects[p] == newObjects[p] {
                addedIndices[i] = BlockClipboard.omitted
                removedIndices[i] = BlockClipboard.omitted
                continue
            }
            count += 1
            replaced.append(p + SIMD3(origin.x, origin.y, origin.z))
            if new?.isAir != false { addedIndices[i] = BlockClipboard.omitted } else { removedIndices[i] = BlockClipboard.omitted }
        }
        func index(_ p: BlockPosition) -> Int { p.x + p.z * before.size.x + p.y * before.size.x * before.size.z }
        let difference = try EntityTree.renderDifference(
            from: EntityTree.renderEntities(before.entities ?? []), to: EntityTree.renderEntities(after.entities ?? []))
        let additions = BlockClipboard(
            dataVersion: after.dataVersion, size: after.size, palette: after.palette, indices: addedIndices,
            objects: after.objects.filter { addedIndices[index($0.position)] != BlockClipboard.omitted }, entities: difference.added.map(\.data))
        count += difference.added.count + difference.removed.count
        let removals = BlockClipboard(
            dataVersion: before.dataVersion, size: before.size, palette: before.palette, indices: removedIndices,
            objects: before.objects.filter { removedIndices[index($0.position)] != BlockClipboard.omitted }, entities: difference.removed.map(\.data))
        var vertices: [PreviewVertex] = []
        var motions: [EntityPartMotion] = []
        var entityParts: [PreviewGeometry] = []
        for (value, erase) in [(additions, false), (removals, true)] {
            let entities = erase ? difference.removed : difference.added
            if let context, !entities.isEmpty {
                let world = try entities.flatMap { entity in
                    try check()
                    let moved = try EntityTree.translated([entity.data], by: origin.vector, dataVersion: value.dataVersion, scope: value.anchorScope)
                    return try WorldEntity.read(.list(type: 10, moved), dataVersion: value.dataVersion, vehicle: entity.vehicle)
                }
                let part = try EntityPreview.group(
                    before: world, after: erase ? [] : world, materials: materials, columns: erase ? sourceContext ?? context : context, check: check)
                entityParts.append(
                    Self(
                        vertices: part.vertices, origin: part.origin, changedCells: 0, replacedEntities: part.replacedEntities,
                        effects: part.effects, motions: part.motions))
            }
            if erase && !showsRemovals { continue }
            var displayed =
                context != nil && !erase
                ? BlockClipboard(
                    dataVersion: value.dataVersion, size: value.size, palette: [.air],
                    indices: [UInt32](repeating: BlockClipboard.omitted, count: value.indices.count), objects: [], entities: value.entities) : value
            if context != nil { displayed.entities = nil }
            if displayed.objects.isEmpty, displayed.entities?.isEmpty != false,
                !displayed.indices.contains(where: { $0 != BlockClipboard.omitted })
            {
                continue
            }
            let mesh = try SurfaceMesh.build(displayed, materials: materials, entities: context == nil ? entities : [], check: check)
            guard vertices.count + mesh.faces.count * 6 <= vertexLimit else {
                throw WorldError.invalid("Detailed preview exceeds 131,072 faces; bounds are shown")
            }
            for face in mesh.faces {
                try check()
                let motion = try displayMotion(face.motion, into: &motions)
                for i in [0, 1, 2, 0, 2, 3] {
                    vertices.append(
                        PreviewVertex(
                            position: SIMD4(face.points[i], face.previewFlags),
                            texture: SIMD4(
                                face.uv[i].x, face.uv[i].y, Float(face.texture),
                                Float(RenderPackPreviewReference((erase ? RenderPreviewRemoved : 0) | (face.overlay ? RenderPreviewOverlay : 0), motion, 0))),
                            color: face.baseColor, shade: face.shade, ambient: face.previewAmbient(at: i)))
                }
            }
        }
        let effects = try (context == nil ? difference.added : []).prefix(EntityEffect.frameLimit)
            .compactMap { try EntityEffect.read($0)?.translated(origin.vector) }
        let geometry = Self(vertices: vertices, origin: origin, changedCells: count, replacedBlocks: replaced, effects: effects, motions: motions)
        guard !entityParts.isEmpty || repairNeighbors && context != nil && !replaced.isEmpty else { return geometry }
        var builder = Builder(origin: origin)
        try builder.append(geometry, check: check)
        for part in entityParts { try builder.append(part, check: check) }
        if repairNeighbors, let context, !replaced.isEmpty {
            try builder.append(PreviewBlocks.build(changed: replaced, columns: context, origin: origin, materials: materials, check: check), check: check)
        }
        return try builder.geometry(check: check)
    }
    package init(
        vertices: [PreviewVertex], origin: BlockPosition, changedCells: Int, replacedBlocks: [BlockPosition] = [], replacedEntities: Set<Data> = [],
        effects: [EntityEffect] = [], remeshColumns: Set<ColumnAddress> = [], motions: [EntityPartMotion] = []
    ) {
        self.vertices = vertices
        self.origin = origin
        self.changedCells = changedCells
        self.replacedBlocks = replacedBlocks
        self.replacedEntities = replacedEntities
        self.effects = effects
        self.remeshColumns = remeshColumns
        self.motions = motions
    }
}
