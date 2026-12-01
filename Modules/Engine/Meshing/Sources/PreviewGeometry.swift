import Assets
import Formats
import Foundation
import RenderStyle
import Voxel
import WorldModel
import simd

package enum PreviewGeometryLimit: LocalizedError {
    case changedCells
    case relitCells
    case faces

    package var errorDescription: String? {
        switch self {
        case .changedCells: return "Large preview: bounds only above 131,072 changed cells"
        case .relitCells: return "Large preview: bounds only above 131,072 relit cells"
        case .faces: return "Detailed preview exceeds 131,072 faces; bounds are shown"
        }
    }
}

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
    package var faceOrigins: [SIMD4<Int32>] = []
    package var replacedBlocks: [BlockPosition] = []
    package var replacedEntities: Set<Data> = []
    package var effects: [EntityEffect] = []
    package var sourceMask: SourceMask?
    package var billboards: [EntityBillboard] = []
    package func position(at index: Int) -> SIMD3<Double> {
        let vertex = vertices[index].position
        let offset = faceOrigins.isEmpty ? .zero : faceOrigins[index / Int(RenderPreviewVertexCount)]
        return origin.vector + SIMD3(Double(offset.x), Double(offset.y), Double(offset.z)) + SIMD3(Double(vertex.x), Double(vertex.y), Double(vertex.z))
    }

    static func offset(from origin: BlockPosition, to point: BlockPosition) throws -> SIMD4<Int32> {
        func component(_ point: Int, _ origin: Int) throws -> Int32 {
            let (difference, overflow) = point.subtractingReportingOverflow(origin)
            guard !overflow, let value = Int32(exactly: difference) else { throw WorldError.invalid("Preview coordinates exceed the supported range") }
            return value
        }
        return try SIMD4(component(point.x, origin.x), component(point.y, origin.y), component(point.z, origin.z), 0)
    }

    package func validateFaceOrigins() throws {
        guard vertices.count % Int(RenderPreviewVertexCount) == 0,
            faceOrigins.isEmpty || faceOrigins.count == vertices.count / Int(RenderPreviewVertexCount) && faceOrigins.allSatisfy({ $0.w == 0 })
        else { throw WorldError.invalid("Invalid preview face origins") }
    }

    package func destinationOnly(check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        try validateFaceOrigins()
        var displayed: [PreviewVertex] = []
        var origins: [SIMD4<Int32>] = []
        for index in stride(from: 0, to: vertices.count, by: Int(RenderPreviewVertexCount)) {
            if index & 4095 == 0 { try check() }
            if RenderPreviewMode(UInt32(vertices[index].texture.w)) != RenderPreviewRemoved {
                displayed.append(contentsOf: vertices[index..<index + Int(RenderPreviewVertexCount)])
                if !faceOrigins.isEmpty { origins.append(faceOrigins[index / Int(RenderPreviewVertexCount)]) }
            }
        }
        var result = Self(
            vertices: displayed, origin: origin, changedCells: changedCells, faceOrigins: origins,
            replacedBlocks: replacedBlocks, replacedEntities: replacedEntities, effects: effects)
        result.sourceMask = sourceMask
        result.billboards = billboards
        return result
    }
    package static let faceLimit = 131_072
    package static let vertexLimit = faceLimit * 6

    static func displayBillboard(_ billboard: EntityBillboard?, into billboards: inout [EntityBillboard]) throws -> UInt32 {
        guard let billboard else { return 0 }
        if let index = billboards.firstIndex(of: billboard) { return UInt32(index + 1) }
        guard billboards.count < Int(RenderBillboardLimit) else { throw WorldError.invalid("Preview exceeds its display transform budget") }
        billboards.append(billboard)
        return UInt32(billboards.count)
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
        private var faceOrigins: [SIMD4<Int32>] = []
        private var changedCells = 0
        package private(set) var replacedBlocks: [BlockPosition] = []
        private var replacedEntities = Set<Data>()
        private var effects: [EntityEffect] = []
        private var billboards: [EntityBillboard] = []

        package init(origin: BlockPosition) { self.origin = origin }

        package mutating func append(_ part: PreviewGeometry, check: @Sendable () throws -> Void = {}) throws {
            try check()
            try part.validateFaceOrigins()
            let offset = try PreviewGeometry.offset(from: origin, to: part.origin)
            guard billboards.count + part.billboards.count <= Int(RenderBillboardLimit) else {
                throw WorldError.invalid("Preview exceeds its display transform budget")
            }
            let firstBillboard = UInt32(billboards.count)
            guard vertices.count + part.vertices.count <= PreviewGeometry.vertexLimit else {
                throw PreviewGeometryLimit.faces
            }
            billboards += part.billboards
            if !part.vertices.isEmpty, !faceOrigins.isEmpty || !part.faceOrigins.isEmpty || offset != .zero {
                if faceOrigins.isEmpty { faceOrigins = Array(repeating: .zero, count: vertices.count / Int(RenderPreviewVertexCount)) }
                for face in 0..<part.vertices.count / Int(RenderPreviewVertexCount) {
                    if face & 4095 == 0 { try check() }
                    let local = part.faceOrigins.isEmpty ? .zero : part.faceOrigins[face]
                    func sum(_ a: Int32, _ b: Int32) throws -> Int32 {
                        guard let value = Int32(exactly: Int64(a) + Int64(b)) else {
                            throw WorldError.invalid("Preview coordinates exceed the supported range")
                        }
                        return value
                    }
                    faceOrigins.append(try SIMD4(sum(offset.x, local.x), sum(offset.y, local.y), sum(offset.z, local.z), 0))
                }
            }
            for (index, vertex) in part.vertices.enumerated() {
                if index & 4095 == 0 { try check() }
                var texture = vertex.texture
                let reference = UInt32(texture.w)
                let billboard = RenderPreviewBillboard(reference)
                texture.w = Float(
                    RenderPackPreviewReference(
                        RenderPreviewMetadata(reference), billboard == 0 ? 0 : firstBillboard + billboard, RenderPreviewLightSample(reference)))
                vertices.append(PreviewVertex(position: vertex.position, texture: texture, color: vertex.color, shade: vertex.shade, ambient: vertex.ambient))
            }
            replacedBlocks += part.replacedBlocks
            replacedBlocks += part.sourceMask?.blocks ?? []
            changedCells += part.changedCells
            replacedEntities.formUnion(part.replacedEntities)
            effects += part.effects.prefix(max(0, EntityEffect.frameLimit - effects.count))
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
                vertices: vertices, origin: origin, changedCells: changedCells, faceOrigins: faceOrigins,
                replacedBlocks: sorted, replacedEntities: replacedEntities, effects: effects, billboards: billboards)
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
        var removed: [BlockPosition] = []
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
            let position = p + SIMD3(origin.x, origin.y, origin.z)
            replaced.append(position)
            if new?.isAir != false {
                addedIndices[i] = BlockClipboard.omitted
                if showsRemovals, sourceContext != nil, old?.isAir == false, old?.isOmitted == false { removed.append(position) }
            } else {
                removedIndices[i] = BlockClipboard.omitted
            }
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
        var billboards: [EntityBillboard] = []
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
                        vertices: part.vertices, origin: part.origin, changedCells: 0, faceOrigins: part.faceOrigins, replacedEntities: part.replacedEntities,
                        effects: part.effects, billboards: part.billboards))
            }
            if erase && (!showsRemovals || sourceContext != nil) { continue }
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
                throw PreviewGeometryLimit.faces
            }
            for face in mesh.faces {
                try check()
                let billboard = try displayBillboard(face.billboard, into: &billboards)
                for i in [0, 1, 2, 0, 2, 3] {
                    vertices.append(
                        PreviewVertex(
                            position: SIMD4(face.points[i], face.previewFlags),
                            texture: SIMD4(
                                face.uv[i].x, face.uv[i].y, Float(face.texture),
                                Float(RenderPackPreviewReference((erase ? RenderPreviewRemoved : 0) | (face.overlay ? RenderPreviewOverlay : 0), billboard, 0))),
                            color: face.baseColor, shade: face.shade, ambient: face.previewAmbient(at: i)))
                }
            }
        }
        let effects = try (context == nil ? difference.added : []).prefix(EntityEffect.frameLimit)
            .compactMap { try EntityEffect.read($0)?.translated(origin.vector) }
        let geometry = Self(vertices: vertices, origin: origin, changedCells: count, replacedBlocks: replaced, effects: effects, billboards: billboards)
        guard !removed.isEmpty || !entityParts.isEmpty || repairNeighbors && context != nil && !replaced.isEmpty else { return geometry }
        var builder = Builder(origin: origin)
        try builder.append(geometry, check: check)
        for part in entityParts { try builder.append(part, check: check) }
        if let sourceContext, !removed.isEmpty {
            try builder.append(
                PreviewBlocks.build(
                    changed: removed, columns: sourceContext, origin: origin, materials: materials, repairNeighbors: false, removing: true, check: check),
                check: check)
        }
        if repairNeighbors, let context, !replaced.isEmpty {
            try builder.append(PreviewBlocks.build(changed: replaced, columns: context, origin: origin, materials: materials, check: check), check: check)
        }
        return try builder.geometry(check: check)
    }
    package init(
        vertices: [PreviewVertex], origin: BlockPosition, changedCells: Int, faceOrigins: [SIMD4<Int32>] = [],
        replacedBlocks: [BlockPosition] = [], replacedEntities: Set<Data> = [],
        effects: [EntityEffect] = [], billboards: [EntityBillboard] = []
    ) {
        self.vertices = vertices
        self.faceOrigins = faceOrigins
        self.origin = origin
        self.changedCells = changedCells
        self.replacedBlocks = replacedBlocks
        self.replacedEntities = replacedEntities
        self.effects = effects
        self.billboards = billboards
    }
}
