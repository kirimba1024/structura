import Assets
import Foundation
import Minecraft
import RenderStyle
import Voxel
import WorldModel

package struct TerrainQuad: Equatable, Sendable {
    package let position: UInt32
    package let surface: UInt32
    package let tint: UInt32
    package let shape: UInt32
    package let light: UInt32
    package var savedLight: UInt32? { surface & RenderTerrainSavedLight != 0 ? light : nil }
    package var reversed: Self { Self(position: position, surface: surface ^ RenderTerrainBackFace, tint: tint, shape: shape, light: savedLight) }
    package init(position: UInt32, surface: UInt32, tint: UInt32, shape: UInt32, light: UInt32? = nil) {
        self.position = position
        self.surface = surface & ~RenderTerrainSavedLight | (light == nil ? 0 : RenderTerrainSavedLight)
        self.tint = tint
        self.shape = shape
        self.light = light ?? 0
    }
}

package struct TerrainSectionDiagnostics: Codable, Sendable {
    var approximations = Set<String>()
    var issues = Set<String>()

    var residentByteCount: Int {
        (approximations.count + issues.count) * 48 + (approximations.reduce(0) { $0 + $1.utf8.count } + issues.reduce(0) { $0 + $1.utf8.count })
    }
}

package struct TerrainPacket: Sendable {
    package static let missingSavedLightIssue =
        "Saved lighting is unavailable or invalidated in some chunks. "
        + "These blocks use editor lighting; local recalculation requires known saved samples and native block properties."
    package static let unverifiedFluidSolidityIssue =
        "Fluid heights and flow are approximate because native block properties are unavailable for these resources."
    package static let unverifiedLightingIssue =
        "Some blocks use approximate lighting because native state properties are unavailable for these resources."
    private static let approximateModelLightingPrefix = "Smooth lighting is approximate for "

    package static func approximateModelLightingIssue(for name: String) -> String {
        "\(approximateModelLightingPrefix)\(name) because its model has non-axis-aligned geometry."
    }

    package static func isApproximateModelLightingIssue(_ message: String) -> Bool {
        message.hasPrefix(approximateModelLightingPrefix)
    }
    package let address: ColumnAddress
    package let opaque: [TerrainQuad]
    package let translucent: [TerrainQuad]
    package var minimumY: Int
    package var maximumY: Int
    package let sourceFingerprint: UInt32
    package var approximateStates: Set<String>
    package var objects: [ObjectQuad] = []
    package var entityRanges: [EntityMeshRange] = []
    package var overlays: [TerrainQuad] = []
    package var issues: Set<String> = []
    package var missingSavedLight: Bool { issues.contains(Self.missingSavedLightIssue) }
    package var billboards: [EntityBillboard] = []
    package var weather: [WeatherColumn] = []
    package var meshedSections = 0
    package var sectionDiagnostics: [Int: TerrainSectionDiagnostics]?
    package var renderIdentity: UUID?
    package var effects: [EntityEffect] = []
    package func hasSameRenderGeometry(as other: Self) -> Bool {
        minimumY == other.minimumY && maximumY == other.maximumY && missingSavedLight == other.missingSavedLight
            && opaque == other.opaque && translucent == other.translucent && overlays == other.overlays && objects == other.objects
            && entityRanges == other.entityRanges && billboards == other.billboards && weather == other.weather && effects == other.effects
    }

    package var byteCount: Int {
        (opaque.count + translucent.count + overlays.count) * MemoryLayout<TerrainQuad>.stride + objects.count * MemoryLayout<ObjectQuad>.stride
            + entityRanges.reduce(0) { $0 + MemoryLayout<EntityMeshRange>.stride + $1.key.count }
            + billboards.count * MemoryLayout<EntityBillboard>.stride
            + weather.count * MemoryLayout<WeatherColumn>.stride
            + effects.count * (MemoryLayout<EntityEffect>.stride + 32)
    }
    package var residentByteCount: Int {
        let quads = (opaque.capacity + translucent.capacity + overlays.capacity) * MemoryLayout<TerrainQuad>.stride
        let objectBytes =
            objects.capacity * MemoryLayout<ObjectQuad>.stride + entityRanges.capacity * MemoryLayout<EntityMeshRange>.stride
            + entityRanges.reduce(0) { $0 + $1.key.count }
        let auxiliary =
            billboards.capacity * MemoryLayout<EntityBillboard>.stride
            + weather.capacity * MemoryLayout<WeatherColumn>.stride + effects.capacity * (MemoryLayout<EntityEffect>.stride + 32)
        let names = approximateStates.reduce(0) { $0 + $1.utf8.count + 32 } + issues.reduce(0) { $0 + $1.utf8.count + 32 }
        let sections = sectionDiagnostics?.reduce(0) { $0 + 64 + $1.value.residentByteCount } ?? 0
        return quads + objectBytes + auxiliary + names + sections + 256
    }
    package init(
        address: ColumnAddress, opaque: [TerrainQuad], translucent: [TerrainQuad], minimumY: Int, maximumY: Int, sourceFingerprint: UInt32,
        approximateStates: Set<String>, objects: [ObjectQuad] = [], entityRanges: [EntityMeshRange] = [], overlays: [TerrainQuad] = [], issues: Set<String> = []
    ) {
        self.address = address
        self.opaque = opaque
        self.translucent = translucent
        self.minimumY = minimumY
        self.maximumY = maximumY
        self.sourceFingerprint = sourceFingerprint
        self.approximateStates = approximateStates
        self.objects = objects
        self.entityRanges = entityRanges
        self.overlays = overlays
        self.issues = issues
    }
}

package enum TerrainMesher {
    private struct TintKey: Hashable {
        let kind: Int
        let cell: Int
        let color: UInt32
    }

    package static func build(
        _ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, blocks: RenderBlockCache? = nil,
        cells: Set<BlockPosition>? = nil, merge: Bool = true, surfaceContext: [ColumnAddress: ChunkColumn]? = nil
    ) -> TerrainPacket {
        build(column, neighbors: neighbors, materials: materials, blocks: blocks, cells: cells, merge: merge, surfaceContext: surfaceContext, check: {})
    }

    package static func build(
        _ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, blocks cachedBlocks: RenderBlockCache? = nil,
        cells selectedCells: Set<BlockPosition>? = nil, merge: Bool = true, surfaceContext: [ColumnAddress: ChunkColumn]? = nil,
        check: @Sendable () throws -> Void
    ) rethrows -> TerrainPacket {
        try build(
            column, neighbors: neighbors, materials: materials, blocks: cachedBlocks, cells: selectedCells, merge: merge, surfaceContext: surfaceContext,
            replacing: nil, sections: nil, weather: nil, check: check)
    }

    package static func remesh(
        _ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, blocks: RenderBlockCache,
        previous: ChunkColumn, previousNeighbors: [ColumnAddress: ChunkColumn], reusing packet: TerrainPacket,
        check: @Sendable () throws -> Void
    ) rethrows -> TerrainPacket {
        guard packet.sectionDiagnostics != nil,
            let sections = try TerrainSectionChanges.affected(
                column, neighbors: neighbors, previous: previous, previousNeighbors: previousNeighbors, check: check)
        else { return try build(column, neighbors: neighbors, materials: materials, blocks: blocks, check: check) }
        let weather =
            column.sections == previous.sections && column.motionBlocking == previous.motionBlocking && column.minimumY == previous.minimumY
            ? packet.weather : nil
        return try build(
            column, neighbors: neighbors, materials: materials, blocks: blocks, cells: nil, merge: true, surfaceContext: nil,
            replacing: packet, sections: sections, weather: weather, check: check)
    }

    private static func build(
        _ column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], materials: MaterialLibrary, blocks cachedBlocks: RenderBlockCache?,
        cells selectedCells: Set<BlockPosition>?, merge: Bool, surfaceContext: [ColumnAddress: ChunkColumn]?,
        replacing previous: TerrainPacket?, sections selectedSections: Set<Int>?, weather: [WeatherColumn]?,
        check: @Sendable () throws -> Void
    ) rethrows -> TerrainPacket {
        try check()
        let selectedRanges = selectedCells.map { points -> [Int: Range<Int>] in
            var ranges: [Int: Range<Int>] = [:]
            for point in points where point.column == column.address {
                let index = point.index
                let previous = ranges[point.section] ?? index..<(index + 1)
                ranges[point.section] = min(previous.lowerBound, index)..<max(previous.upperBound, index + 1)
            }
            return ranges
        }
        let sections = column.sections.keys.filter { selectedRanges?[$0] != nil || selectedRanges == nil && selectedSections?.contains($0) != false }.sorted()
        let requiredSections = selectedRanges != nil || selectedSections != nil ? Set(sections.flatMap { [$0 - 1, $0, $0 + 1] }) : nil
        var opaque: [TerrainQuad] = []
        var translucent: [TerrainQuad] = []
        var overlays: [TerrainQuad] = []
        var diagnostics = previous?.sectionDiagnostics ?? [:]
        for section in selectedSections ?? [] { diagnostics[section] = nil }
        if !sections.isEmpty { opaque.reserveCapacity(selectedSections == nil ? 16_384 : min(16_384, sections.count * 1024)) }
        var joins: [UInt32] = [0]
        var fluids: [String: UInt32] = [:]
        let grassLayer = materials.layers["grass_block_top"]
        let fluidStates = [BlockState(name: "minecraft:water", properties: ["level": "0"]), BlockState(name: "minecraft:lava", properties: ["level": "0"])]
        var blockStates = [BlockState.air]
        var blocks = [RenderBlock.air]
        var states: [BlockState: UInt32] = [.air: 0]
        var prepared: [ColumnAddress: [Int: [UInt32]]] = [:]
        let columns = [column] + column.address.neighbors.sorted().compactMap { neighbors[$0] }
        func prepare(_ input: ChunkColumn, check: @Sendable () throws -> Void) rethrows -> [Int: [UInt32]] {
            try check()
            var pages: [Int: [UInt32]] = [:]
            for y in input.sections.keys.sorted() where requiredSections?.contains(y) != false {
                try check()
                let page = input.sections[y]!
                pages[y] = try page.palette.enumerated().map { index, state in
                    if index & 63 == 0 { try check() }
                    let id: UInt32
                    if let ready = states[state] {
                        id = ready
                    } else {
                        id = UInt32(blocks.count)
                        states[state] = id
                        let block = cachedBlocks?.block(state) ?? RenderBlock(state: state, materials: materials)
                        blocks.append(block)
                        blockStates.append(state)
                        if block.joinDirections != 0 {
                            if fluids[state.name] == nil { fluids[state.name] = UInt32(fluids.count + 1) }
                            joins.append(fluids[state.name]!)
                        } else {
                            joins.append(0)
                        }
                    }
                    if input.address == column.address, selectedSections?.contains(y) != false {
                        if blocks[Int(id)].approximate { diagnostics[y, default: .init()].approximations.insert(state.name) }
                        if blocks[Int(id)].ambiguousModel {
                            diagnostics[y, default: .init()].issues.insert(
                                "Ambiguous block model for \(state.identifier). Showing approximate geometry; the original data and resources are preserved.")
                        }
                    }
                    return id
                }
            }
            return pages
        }
        for input in columns { prepared[input.address] = try prepare(input, check: check) }
        let surfaceColumns = surfaceContext.map { context in ([column.address] + column.address.neighbors.sorted()).compactMap { context[$0] } }
        var surfacePalettes: [ColumnAddress: [Int: [UInt32]]] = [:]
        for input in surfaceColumns ?? [] { surfacePalettes[input.address] = try prepare(input, check: check) }
        let occludes = blocks.map { $0.occlusion.allSatisfy { $0 == .full } }
        let fullFaces: [UInt8] = blocks.map { block in
            block.occlusion.enumerated().reduce(0) { mask, face in
                face.element == .full ? mask | (1 << face.offset) : mask
            }
        }
        let contained = blocks.map(\.contained)
        let air = blocks.map(\.isAir)
        let fluidKinds = blockStates.map(FluidKind.of)
        let fluidHeights = blockStates.map(FluidSurface.levelHeight)
        let fluidMaterials = try fluidStates.enumerated().map { index, state in
            try check()
            return fluidKinds.contains(index + 1) ? materials.material(state) : nil
        }
        let tintKinds = blockStates.map(BiomeColors.kind)
        let fluidTintKinds = fluidStates.map(BiomeColors.kind)
        var cells: [Int: [UInt32]] = [:]
        for y in column.sections.keys.sorted() where requiredSections?.contains(y) != false {
            try check()
            let page = column.sections[y]!
            let palette = prepared[column.address]![y]!
            cells[y] =
                page.indices.uniformValue.map { Array(repeating: palette[Int($0)], count: ChunkLayout.cells) }
                ?? page.indices.map { palette[Int($0)] }
        }
        let offsets = SectionHalo.neighbors
        var meshedSections = 0
        for sy in sections {
            try check()
            let palette = prepared[column.address]![sy]!
            if palette.allSatisfy({ air[Int($0)] && fluidKinds[Int($0)] == 0 }) { continue }
            meshedSections += 1
            let sectionCells = cells[sy]!
            let halo = try buildHalo(section: sy, address: column.address, columns: columns, palettes: prepared, center: cells, check: check)
            let surfaceHalo =
                try surfaceColumns.map { try buildHalo(section: sy, address: column.address, columns: $0, palettes: surfacePalettes, check: check) } ?? halo
            if palette.allSatisfy({ blocks[Int($0)].contained && occludes[Int($0)] }) {
                var covered = true
                for a in 1...ChunkLayout.side {
                    for b in 1...ChunkLayout.side {
                        for index in [
                            a + b * SectionHalo.side, a + b * SectionHalo.side + (SectionHalo.side - 1) * SectionHalo.layer, a + b * SectionHalo.layer,
                            a + (SectionHalo.side - 1) * SectionHalo.side + b * SectionHalo.layer, a * SectionHalo.side + b * SectionHalo.layer,
                            (SectionHalo.side - 1) + a * SectionHalo.side + b * SectionHalo.layer,
                        ] {
                            if !occludes[Int(halo[index])] {
                                covered = false
                                break
                            }
                        }
                        if !covered { break }
                    }
                    if !covered { break }
                }
                if covered { continue }
            }
            var tints: [TintKey: UInt32] = [:]
            var usesApproximateFluidSolidity = false
            var usesUnverifiedLightProperties = false
            var approximateLightingStates = Set<Int>()
            let savedLight = TerrainLighting.halo(column: column, neighbors: neighbors, section: sy)
            let range = selectedRanges?[sy] ?? 0..<ChunkLayout.cells
            for start in stride(from: range.lowerBound, to: range.upperBound, by: 256) {
                try check()
                let batch = start..<min(start + 256, range.upperBound)
                if sectionCells[batch].allSatisfy({ $0 == 0 }) { continue }
                for index in batch {
                    let id = sectionCells[index]
                    let fluid = fluidKinds[Int(id)]
                    if air[Int(id)] && fluid == 0 { continue }
                    let x = index & ChunkLayout.localMask
                    let z = (index >> ChunkLayout.coordinateBits) & ChunkLayout.localMask
                    let y = sy * ChunkLayout.side + (index >> (ChunkLayout.coordinateBits * 2))
                    let center = x + 1 + (z + 1) * SectionHalo.side + ((index >> (ChunkLayout.coordinateBits * 2)) + 1) * SectionHalo.layer
                    let point = BlockPosition(x: column.address.x * ChunkLayout.side + x, y: y, z: column.address.z * ChunkLayout.side + z)
                    if let selectedCells, !selectedCells.contains(point) { continue }
                    if contained[Int(id)],
                        fullFaces[Int(halo[center - 1])] & 2 != 0,
                        fullFaces[Int(halo[center + 1])] & 1 != 0,
                        fullFaces[Int(halo[center - SectionHalo.layer])] & 8 != 0,
                        fullFaces[Int(halo[center + SectionHalo.layer])] & 4 != 0,
                        fullFaces[Int(halo[center - SectionHalo.side])] & 32 != 0,
                        fullFaces[Int(halo[center + SectionHalo.side])] & 16 != 0
                    {
                        continue
                    }
                    let block = blocks[Int(id)]
                    func tinted(_ color: UInt32, kind: Int?) -> UInt32 {
                        guard materials.biomes != nil, let kind else { return color }
                        let key = TintKey(kind: kind, cell: x + z * ChunkLayout.side + (y & 12) * 64, color: color)
                        if let cached = tints[key] { return cached }
                        let value = BiomeBlend.tint(kind: kind, at: point, column: column, neighbors: neighbors, colors: materials.biomes, otherwise: color)
                        tints[key] = value
                        return value
                    }
                    let position = RenderPackPosition(UInt32(x), Int32(y), UInt32(z))
                    func light(
                        _ face: Int, boundary: Bool = true, corners: SIMD4<UInt8> = SIMD4(0, 1, 2, 3),
                        coordinates: [SIMD2<Float>]? = nil, smooth: Bool = true
                    ) -> UInt32? {
                        TerrainLighting.packed(
                            face: face, center: center, light: savedLight, halo: surfaceHalo, solid: occludes, boundary: boundary, corners: corners,
                            coordinates: coordinates, smooth: smooth)
                    }
                    func hidden(_ face: Int, _ coverage: FaceMask) -> Bool {
                        let otherID = halo[center + offsets[face]]
                        let other = blocks[Int(otherID)]
                        return other.occlusion[face ^ 1].contains(coverage)
                            || (block.joinDirections & UInt8(1 << face) != 0 && other.joinDirections & UInt8(1 << (face ^ 1)) != 0
                                && joins[Int(otherID)] == joins[Int(id)] && other.boundary[face ^ 1].contains(coverage))
                    }
                    func appendBack(_ quad: TerrainQuad, face: Int, coverage: FaceMask) {
                        let other = blocks[Int(surfaceHalo[center + offsets[face]])]
                        let covered = other.doubleSidedBoundary[face ^ 1].union(other.occlusion[face ^ 1])
                        guard !covered.contains(coverage) else { return }
                        if quad.shape == 0, coverage == .full, !covered.isEmpty {
                            for shape in TerrainFaceClip.remaining(covered, face: face) {
                                opaque.append(
                                    TerrainQuad(
                                        position: quad.position, surface: quad.surface ^ (RenderTerrainBackFace), tint: quad.tint, shape: shape,
                                        light: quad.savedLight))
                            }
                        } else {
                            opaque.append(quad.reversed)
                        }
                    }
                    if fluid != 0 {
                        let pure = block.water || fluid == 2
                        var faces: UInt8 = 0
                        for face in 0..<6 {
                            let neighbor = Int(halo[center + offsets[face]])
                            if fluidKinds[neighbor] == fluid || (face != 3 && blocks[neighbor].occlusion[face ^ 1] == .full) { continue }
                            if !pure && block.occlusion[face] == .full { continue }
                            faces |= 1 << face
                        }
                        if faces != 0 {
                            let material = fluidMaterials[fluid - 1]!
                            let shape = FluidSurface.shape(at: center, kind: fluid, halo: surfaceHalo, kinds: fluidKinds, heights: fluidHeights) { sampleID in
                                if let solid = blocks[sampleID].fluidSolid { return solid }
                                usesApproximateFluidSolidity = true
                                return occludes[sampleID]
                            }
                            let tint = tinted(material.tint, kind: fluidTintKinds[fluid - 1])
                            let flow =
                                faces & (1 << 3) == 0
                                ? nil
                                : FluidSurface.flowAngle(
                                    FluidSurface.flow(at: center, kind: fluid, halo: surfaceHalo, kinds: fluidKinds, heights: fluidHeights) { sampleID in
                                        if sampleID == 0 { return false }
                                        if let value = blocks[sampleID].fluidMotionBlocking { return value }
                                        usesApproximateFluidSolidity = true
                                        return occludes[sampleID]
                                    })
                            for face in 0..<6 where faces & (1 << face) != 0 {
                                if face == 3, blocks[Int(halo[center + SectionHalo.layer])].occlusion[2] == .full,
                                    FluidSurface.flatHeight(shape) == RenderFluidCornerMask
                                {
                                    continue
                                }
                                let quad = TerrainQuad(
                                    position: position,
                                    surface: UInt32(material.faces[face == 3 && flow != nil ? 0 : face]) | UInt32(face) << RenderTerrainFaceShift
                                        | (fluid == 1 ? MaterialKind.translucent.rawValue << RenderTerrainKindShift : 0) | (face == 3 ? flow ?? 0 : 0),
                                    tint: tint, shape: shape | (face == 3 && flow != nil ? RenderFluidFlowFlag : 0),
                                    light: light(face))
                                if fluid == 1 { translucent.append(quad) } else { opaque.append(quad) }
                            }
                        }
                        if pure { continue }
                    }
                    func ambient(_ face: Int, corners: SIMD4<UInt8> = SIMD4(0, 1, 2, 3)) -> UInt32 {
                        block.kind != .translucent && (block.luminance ?? 0) == 0
                            ? AmbientOcclusion.packed(face: face, center: center, halo: surfaceHalo, solid: occludes, corners: corners) : 0
                    }
                    if let material = block.fallback {
                        if material.isCross {
                            for face in 6...7 {
                                for reverse in [UInt32(0), RenderTerrainBackFace] {
                                    opaque.append(
                                        TerrainQuad(
                                            position: position,
                                            surface: UInt32(material.faces[0]) | UInt32(face) << RenderTerrainFaceShift | block.surface.rawValue
                                                << RenderTerrainKindShift | reverse, tint: tinted(material.tint, kind: tintKinds[Int(id)]), shape: 0,
                                            light: light(face)))
                                }
                            }
                            continue
                        }
                        if block.luminance == nil { usesUnverifiedLightProperties = true }
                        let shape: UInt32 = block.water && !blocks[Int(halo[center + SectionHalo.layer])].water ? 1 : 0
                        for face in 0..<6 where !hidden(face, .full) {
                            let tint = material.faces[face] == grassLayer ? MaterialLibrary.grassTint : material.tint
                            let quad = TerrainQuad(
                                position: position,
                                surface: UInt32(material.faces[face]) | UInt32(face) << RenderTerrainFaceShift | block.surface.rawValue
                                    << RenderTerrainKindShift | ambient(face),
                                tint: material.faces[face] == grassLayer || blockStates[Int(id)].name != "minecraft:grass_block"
                                    ? tinted(tint, kind: tintKinds[Int(id)]) : tint, shape: shape, light: light(face, smooth: (block.luminance ?? 0) == 0))
                            if block.kind == .translucent {
                                translucent.append(quad)
                            } else {
                                opaque.append(quad)
                                if block.emitsBackFaces, block.kind == .cutout { appendBack(quad, face: face, coverage: .full) }
                            }
                        }
                    } else {
                        let seed = seed(x: column.address.x * ChunkLayout.side + x, y: y, z: column.address.z * ChunkLayout.side + z)
                        for (part, group) in block.groups.enumerated() {
                            let model = group.choose(seed &+ UInt64(part) &* 0x9e37_79b9_7f4a_7c15)
                            let smooth = model.ambientOcclusion && (block.luminance ?? 0) == 0
                            if model.ambientOcclusion && block.luminance == nil { usesUnverifiedLightProperties = true }
                            if smooth && model.approximateLighting { approximateLightingStates.insert(Int(id)) }
                            for face in model.faces {
                                if let side = face.cull, hidden(side, face.coverage) { continue }
                                let lighting =
                                    smooth && face.coverage == .full && occludes[Int(id)] ? ambient(face.direction, corners: face.ambientCorners) : 0
                                let surface = block.surface(for: face)
                                let quad = TerrainQuad(
                                    position: position,
                                    surface: UInt32(face.texture) | UInt32(face.direction) << RenderTerrainFaceShift | surface.rawValue
                                        << RenderTerrainKindShift | lighting,
                                    tint: face.tinted ? tinted(block.tint, kind: tintKinds[Int(id)]) : 0xffff_ffff, shape: face.shape,
                                    light: light(
                                        face.direction, boundary: face.cull != nil, corners: face.ambientCorners,
                                        coordinates: face.lightCoordinates, smooth: smooth))
                                if face.overlay {
                                    overlays.append(quad)
                                } else if surface.material.alpha == .blend {
                                    translucent.append(quad)
                                } else {
                                    opaque.append(quad)
                                    if block.emitsBackFaces, face.doubleSided {
                                        if let side = face.cull { appendBack(quad, face: side, coverage: face.coverage) } else { opaque.append(quad.reversed) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if usesApproximateFluidSolidity { diagnostics[sy, default: .init()].issues.insert(TerrainPacket.unverifiedFluidSolidityIssue) }
            if usesUnverifiedLightProperties { diagnostics[sy, default: .init()].issues.insert(TerrainPacket.unverifiedLightingIssue) }
            for id in approximateLightingStates {
                diagnostics[sy, default: .init()].issues.insert(TerrainPacket.approximateModelLightingIssue(for: blockStates[id].name))
            }
        }
        if merge {
            opaque = try QuadMerge.merge(opaque, check: check)
            overlays = try QuadMerge.merge(overlays, check: check)
        }
        if let previous, let selectedSections {
            opaque = try replacingSections(in: previous.opaque, with: opaque, at: selectedSections, by: QuadMerge.precedes, check: check)
            translucent = try replacingSections(
                in: previous.translucent, with: translucent, at: selectedSections,
                by: {
                    RenderPositionY($0.position) < RenderPositionY($1.position)
                }, check: check)
            overlays = try replacingSections(in: previous.overlays, with: overlays, at: selectedSections, by: QuadMerge.precedes, check: check)
        }
        var minimumY = Int.max
        var maximumY = Int.min
        var missingSavedLight = column.light == nil
        for quads in [opaque, translucent, overlays] {
            for (index, quad) in quads.enumerated() {
                if index & 4095 == 0 { try check() }
                let y = Int(RenderPositionY(quad.position))
                let face = quad.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask
                let height =
                    quad.shape & RenderMergedShape != 0 && (face < 2 || face > 3) ? Int(quad.shape >> RenderMergedExtentBits & RenderMergedExtentMask) + 1 : 1
                minimumY = min(minimumY, y)
                maximumY = max(maximumY, y + height)
                if quad.savedLight == nil { missingSavedLight = true }
            }
        }
        if minimumY == Int.max {
            minimumY = 0
            maximumY = 1
        }
        var packet = TerrainPacket(
            address: column.address, opaque: opaque, translucent: translucent,
            minimumY: minimumY, maximumY: maximumY, sourceFingerprint: column.fingerprint, approximateStates: [])
        if selectedCells == nil, merge, surfaceContext == nil { packet.sectionDiagnostics = diagnostics }
        packet.meshedSections = meshedSections
        packet.overlays = overlays
        packet.weather = try weather ?? WeatherColumns.build(column, materials: materials, check: check)
        packet.issues.formUnion(column.lightIssues ?? [])
        packet.issues.formUnion(column.localLightIssues ?? [])
        if let issue = column.motionBlockingIssue { packet.issues.insert(issue) }
        for section in diagnostics.values {
            packet.approximateStates.formUnion(section.approximations)
            packet.issues.formUnion(section.issues)
        }
        if column.sourceBytes > 0 && missingSavedLight {
            packet.issues.insert(TerrainPacket.missingSavedLightIssue)
        }
        if let records = column.quarantined, !records.isEmpty {
            packet.issues.insert(
                "Chunk \(column.address.x), \(column.address.z): \(records.count.formatted()) saved records are quarantined. Healthy terrain remains available; their original NBT is preserved. Review nearby records in Issues."
            )
        }
        return packet
    }

    private static func replacingSections(
        in previous: [TerrainQuad], with replacement: [TerrainQuad], at sections: Set<Int>, by precedes: (TerrainQuad, TerrainQuad) -> Bool,
        check: @Sendable () throws -> Void
    ) rethrows -> [TerrainQuad] {
        if sections.isEmpty { return previous }
        if previous.isEmpty { return replacement }
        var result: [TerrainQuad] = []
        result.reserveCapacity(previous.count)
        var next = 0
        for (index, quad) in previous.enumerated() {
            if index & 4095 == 0 { try check() }
            let section = floorDiv(Int(RenderPositionY(quad.position)), ChunkLayout.side)
            if sections.contains(section) { continue }
            while next < replacement.count, precedes(replacement[next], quad) {
                if next & 4095 == 0 { try check() }
                result.append(replacement[next])
                next += 1
            }
            result.append(quad)
        }
        result.append(contentsOf: replacement[next...])
        return result
    }

    private static func buildHalo(
        section sy: Int, address: ColumnAddress, columns: [ChunkColumn], palettes: [ColumnAddress: [Int: [UInt32]]], center: [Int: [UInt32]]? = nil,
        check: @Sendable () throws -> Void
    ) rethrows -> [UInt32] {
        var halo = [UInt32](repeating: 0, count: SectionHalo.cells)
        for input in columns {
            try check()
            let dx = (input.address.x - address.x) * ChunkLayout.side
            let dz = (input.address.z - address.z) * ChunkLayout.side
            let xRange = SectionHalo.sourceRange(input.address.x - address.x)
            let zRange = SectionHalo.sourceRange(input.address.z - address.z)
            for sourceY in (sy - 1)...(sy + 1) {
                guard let source = input.sections[sourceY] else { continue }
                let dy = (sourceY - sy) * ChunkLayout.side
                let lookup = palettes[input.address]![sourceY]!
                let centerCells = input.address == address ? center?[sourceY] : nil
                for y in SectionHalo.sourceRange(sourceY - sy) {
                    for z in zRange {
                        for x in xRange {
                            let index = x + z * ChunkLayout.side + y * ChunkLayout.layer
                            halo[(x + dx + 1) + (z + dz + 1) * SectionHalo.side + (y + dy + 1) * SectionHalo.layer] =
                                centerCells?[index] ?? lookup[Int(source.indices[index])]
                        }
                    }
                }
            }
        }
        return halo
    }

    package static func seed(x: Int, y: Int, z: Int) -> UInt64 {
        var value =
            UInt64(truncatingIfNeeded: x) &* 0x9e37_79b9_7f4a_7c15 ^ UInt64(truncatingIfNeeded: y) &* 0xbf58_476d_1ce4_e5b9 ^ UInt64(truncatingIfNeeded: z)
        value = (value ^ (value >> 30)) &* 0xbf58_476d_1ce4_e5b9
        value = (value ^ (value >> 27)) &* 0x94d0_49bb_1331_11eb
        return value ^ (value >> 31)
    }
}
