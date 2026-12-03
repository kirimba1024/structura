import Formats
import Foundation
import WorldModel

package struct StructureGeneration: Sendable {
    package static let cellLimit = 2_097_152
    package let source: BlockClipboard
    package let profile: GenerationProfile
    package let bounds: BlockSelection
    package let protected: [Bool]
    package let heights: [Float]
    private let baseHeights: [Float]
    private let outsidePassengers: Set<BlockPosition>
    package let footprint: [Bool]
    package var size: SIMD3<Int> { bounds.dimensions }
    package var sourceOffset: BlockPosition { .zero - bounds.lower }

    package struct ContextRead: Sendable {
        package let profile: GenerationProfile
        package let bounds: BlockSelection
        let offset: BlockPosition
        let exteriorIsAir: Bool

        package func environment(_ capture: BlockClipboard, for layout: StructureGeneration, check: @Sendable () throws -> Void) throws -> GenerationEnvironment
        {
            try layout.environment(containing: capture, at: offset, exteriorIsAir: exteriorIsAir, check: check)
        }
    }

    package static func contextRead(
        for selection: BlockSelection, in structureBounds: BlockSelection?, generator: StructureGenerator, profile: GenerationProfile
    ) throws -> ContextRead {
        try selection.validateEdit()
        let profile = try profile.applicable(to: generator)
        let context = try contextBounds(for: selection.dimensions, profile: profile)
        let region = BlockSelection(selection.lower + context.lower, selection.lower + context.upper)
        let bounds: BlockSelection
        if let structureBounds {
            let lower = BlockPosition(
                x: max(region.lower.x, structureBounds.lower.x), y: max(region.lower.y, structureBounds.lower.y),
                z: max(region.lower.z, structureBounds.lower.z))
            let upper = BlockPosition(
                x: min(region.upper.x, structureBounds.upper.x), y: min(region.upper.y, structureBounds.upper.y),
                z: min(region.upper.z, structureBounds.upper.z))
            guard lower.x <= upper.x, lower.y <= upper.y, lower.z <= upper.z else {
                throw WorldError.invalid("Select part of the structure to generate around it")
            }
            bounds = BlockSelection(lower, upper)
        } else {
            bounds = region
        }
        try bounds.validateEdit()
        return ContextRead(profile: profile, bounds: bounds, offset: bounds.lower - region.lower, exteriorIsAir: structureBounds != nil)
    }

    package static func contextBounds(for sourceSize: SIMD3<Int>, profile: GenerationProfile) throws -> BlockSelection {
        try profile.validate()
        let margin = profile.margin
        let size = sourceSize &+ SIMD3(margin * 2, profile.depth * 2 + margin + 7, margin * 2)
        guard sourceSize.min() > 0, sourceSize.max() <= cellLimit,
            size.y <= 4096, size.x <= cellLimit / size.z / size.y
        else { throw WorldError.invalid("Generation supports up to 2,097,152 context cells; select a smaller structure or reduce the profile") }
        let lower = BlockPosition(x: -margin, y: -profile.depth * 2 - 2, z: -margin)
        return BlockSelection(lower, lower + (size &- SIMD3(repeating: 1)))
    }

    package static func prepare(
        _ source: BlockClipboard, profile: GenerationProfile = GenerationProfile(), protectedCells: [Bool]? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> Self {
        try check()
        try source.validate()
        let bounds = try contextBounds(for: source.size, profile: profile)
        guard protectedCells == nil || protectedCells?.count == source.indices.count else {
            throw WorldError.invalid("Generation protection does not match the structure")
        }
        let margin = profile.margin
        let size = bounds.dimensions
        guard let envelope = try StructureEnvelope.envelopeMask(source, check: check) else {
            throw WorldError.invalid("Generation needs a structure with occupied blocks")
        }
        let plane = size.x * size.z
        let offset = BlockPosition.zero - bounds.lower
        var protection = [Bool](repeating: false, count: plane * size.y)
        var footprint = [Bool](repeating: false, count: plane)
        var bases = [Float](repeating: .infinity, count: plane)
        func index(_ point: BlockPosition) -> Int { point.x + point.z * size.x + point.y * plane }
        for (i, included) in envelope.cells.enumerated() {
            if i & 4095 == 0 { try check() }
            guard included else { continue }
            let p = position(i, size: envelope.size) - envelope.offset + offset
            protection[index(p)] = true
        }
        for i in source.indices.indices {
            if i & 4095 == 0 { try check() }
            let state = source.indices[i]
            let p = position(i, size: source.size) + offset
            if protectedCells?[i] == true { protection[index(p)] = true }
            guard state != BlockClipboard.omitted, !source.palette[Int(state)].isAir else { continue }
            protection[index(p)] = true
            let column = p.x + p.z * size.x
            bases[column] = min(bases[column], Float(p.y - 1))
            footprint[column] = true
        }
        for anchor in source.objects.map(\.position) {
            guard BlockVolumeIndex.index(anchor, size: source.size) != nil else { throw WorldError.invalid("An object lies outside the selected structure") }
            protection[index(anchor + offset)] = true
        }
        let entities = try WorldEntity.read(.list(type: 10, source.entities ?? []), dataVersion: source.dataVersion)
        var outsidePassengers = Set<BlockPosition>()
        for entity in entities {
            try check()
            let anchor = entityBlock(entity)
            let position = anchor + offset
            if BlockVolumeIndex.index(anchor, size: source.size) != nil {
                protection[index(position)] = true
            } else {
                guard entity.vehicle != nil else { throw WorldError.invalid("An object lies outside the selected structure") }
                if bounds.contains(anchor) { outsidePassengers.insert(position) }
            }
        }
        for i in protection.indices where protection[i] { footprint[i % plane] = true }
        let samples = bases.map(\.isFinite)
        let nearest = try VoxelMorphology.nearestFeatures(samples, size: SIMD3(size.x, 1, size.z), check: check)
        let field = try StructureEnvelope.heightField(source, size: size, margin: margin, check: check)
        let heights = samples.indices.map { column -> Float in
            let fallback = bases[Int(nearest[column])]
            let surface = field.map { $0[column] - Float(margin) + Float(offset.y) } ?? fallback
            return min(surface, fallback)
        }
        return Self(
            source: source, profile: profile, bounds: bounds, protected: protection, heights: heights, baseHeights: bases,
            outsidePassengers: outsidePassengers, footprint: footprint)
    }

    package func build(
        _ generator: StructureGenerator, seed: Int, environment: GenerationEnvironment = .air, heightField: [Float]? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> GeneratedStructure {
        try check()
        let context: BlockClipboard?
        switch environment {
        case .air: context = nil
        case .sampled(let value):
            try value.validate()
            guard value.size == size, value.dataVersion == source.dataVersion else {
                throw WorldError.invalid("Generation context does not match the structure")
            }
            context = value
        }
        var heights = try surfaceHeights(context: context, explicit: heightField, check: check)
        for column in heights.indices where baseHeights[column].isFinite { heights[column] = baseHeights[column] }
        for i in protected.indices where protected[i] {
            if i & 4095 == 0 { try check() }
            heights[i % heights.count] = min(heights[i % heights.count], Float(i / heights.count - 1))
        }
        let geometry: GenerationGeometry
        switch generator {
        case .ground: geometry = try ground(heights: heights, seed: seed, check: check)
        case .dome: geometry = try dome(heights: heights, seed: seed, check: check)
        }
        let materials = [
            BlockState.air, try BlockCatalog.resolve("grass_block"), try BlockCatalog.resolve("dirt"), try BlockCatalog.resolve("stone"),
            try BlockCatalog.resolve("coarse_dirt"), try BlockCatalog.resolve("andesite"), try BlockCatalog.resolve("glass"),
        ]
        var indices = [UInt32](repeating: BlockClipboard.omitted, count: protected.count)
        let objectPositions = Set(context?.objects.map(\.position) ?? [])
        let entities = try WorldEntity.read(.list(type: 10, context?.entities ?? []), dataVersion: context?.dataVersion)
        var entityPositions = outsidePassengers
        for entity in entities {
            try check()
            entityPositions.insert(Self.entityBlock(entity))
        }
        var added = 0
        var removed = 0
        var waterRemoved = 0
        var low = BlockPosition(x: size.x, y: size.y, z: size.z)
        var high = BlockPosition(x: -1, y: -1, z: -1)
        for i in indices.indices {
            if i & 4095 == 0 { try check() }
            let target = geometry.materials[i]
            guard target != BlockClipboard.omitted, !protected[i] else { continue }
            let p = Self.position(i, size: size)
            let local = p - sourceOffset
            let authored = BlockVolumeIndex.index(local, size: source.size).flatMap { index in
                let state = source.indices[index]
                return state == BlockClipboard.omitted ? nil : source.palette[Int(state)]
            }
            let existing = authored ?? context?.state(p) ?? (context == nil ? .air : nil)
            guard let existing else {
                throw WorldError.invalid("Generation reached unknown surroundings; load the complete region or work on a separate island")
            }
            let state = materials[Int(target)]
            if objectPositions.contains(p) || entityPositions.contains(p) {
                if existing != state, !state.isAir {
                    throw WorldError.invalid("The generated surface intersects an object with data; adjust the profile or selection")
                }
                continue
            }
            guard state != existing || (context == nil && target == 0 && generator == .dome) else { continue }
            if existing.name == "minecraft:water" || existing.properties["waterlogged"] == "true" { waterRemoved += 1 }
            if state.isAir, !existing.isAir {
                removed += 1
            } else if !state.isAir {
                added += 1
            }
            indices[i] = target
            low = BlockPosition(x: min(low.x, p.x), y: min(low.y, p.y), z: min(low.z, p.z))
            high = BlockPosition(x: max(high.x, p.x), y: max(high.y, p.y), z: max(high.z, p.z))
        }
        guard high.x >= 0 else { throw WorldError.invalid("This profile would not change any blocks") }
        let croppedSize = BlockSelection(low, high).dimensions
        var cropped: [UInt32] = []
        cropped.reserveCapacity(croppedSize.x * croppedSize.y * croppedSize.z)
        for y in low.y...high.y {
            for z in low.z...high.z {
                try check()
                let start = low.x + z * size.x + y * size.x * size.z
                cropped.append(contentsOf: indices[start..<(start + croppedSize.x)])
            }
        }
        let patch = BlockClipboard(dataVersion: source.dataVersion, size: croppedSize, palette: materials, indices: cropped, objects: [])
        return GeneratedStructure(
            patch: try patch.compactingPalette(), offset: bounds.lower + low, added: added, removed: removed, waterRemoved: waterRemoved,
            groundCells: geometry.groundCells, glassCells: geometry.glassCells, interiorCells: geometry.interiorCells)
    }

    private func surfaceHeights(context: BlockClipboard?, explicit: [Float]?, check: @Sendable () throws -> Void) throws -> [Float] {
        if let explicit {
            guard explicit.count == heights.count, explicit.allSatisfy({ $0.isFinite && $0 >= Float(bounds.lower.y + 2) && $0 < Float(bounds.upper.y - 2) })
            else {
                throw WorldError.invalid("Invalid generation height field")
            }
            return explicit.map { $0 - Float(bounds.lower.y) }
        }
        guard let context else { return heights }
        let distances = try VoxelMorphology.squaredDistances(to: footprint, size: SIMD3(size.x, 1, size.z), check: check)
        var result = heights
        for column in result.indices {
            if column & 1023 == 0 { try check() }
            guard !footprint[column] else { continue }
            let expected = Int(heights[column].rounded(.down))
            let x = column % size.x
            let z = column / size.x
            for y in stride(from: min(size.y - 2, expected + 4), through: max(1, expected - profile.depth), by: -1) {
                guard let state = context.state(BlockPosition(x: x, y: y, z: z)), !state.isAir,
                    state.name != "minecraft:water", state.name != "minecraft:lava"
                else { continue }
                let blend = min(1, sqrt(Double(distances[column])) / Double(profile.clearance + profile.rim + 2))
                result[column] = heights[column] + Float(blend) * (Float(y) - heights[column])
                break
            }
        }
        return result
    }

    package static func position(_ index: Int, size: SIMD3<Int>) -> BlockPosition {
        BlockPosition(x: index % size.x, y: index / (size.x * size.z), z: index / size.x % size.z)
    }

    private static func entityBlock(_ entity: WorldEntity) -> BlockPosition {
        let point = entity.position
        return BlockPosition(x: Int(floor(point.x)), y: Int(floor(point.y)), z: Int(floor(point.z)))
    }

    package func environment(
        containing value: BlockClipboard, at offset: BlockPosition, exteriorIsAir: Bool,
        check: @Sendable () throws -> Void = {}
    ) throws -> GenerationEnvironment {
        try value.validate()
        var palette = value.palette
        let air = UInt32(palette.firstIndex(of: .air) ?? palette.count)
        if Int(air) == palette.count { palette.append(.air) }
        var indices = [UInt32](repeating: exteriorIsAir ? air : BlockClipboard.omitted, count: protected.count)
        for i in value.indices.indices {
            if i & 4095 == 0 { try check() }
            let p = Self.position(i, size: value.size) + offset
            guard let target = BlockVolumeIndex.index(p, size: size) else { throw WorldError.invalid("Generation context lies outside the requested region") }
            indices[target] = value.indices[i]
        }
        let objects = try value.objects.map { try $0.translated(by: offset, dataVersion: value.dataVersion) }
        let entities = try value.entities.map { try EntityTree.translated($0, by: offset.vector, dataVersion: value.dataVersion, scope: value.anchorScope) }
        return .sampled(
            BlockClipboard(
                dataVersion: value.dataVersion, size: size, palette: palette, indices: indices, objects: objects, entities: entities,
                entityScope: value.anchorScope))
    }

    static func noise(_ x: Double, _ y: Double, _ z: Double, seed: Int) -> Double {
        var bits = UInt64(bitPattern: Int64(seed)) &+ 0x9e37_79b9_7f4a_7c15
        bits = (bits ^ (bits >> 30)) &* 0xbf58_476d_1ce4_e5b9
        bits = (bits ^ (bits >> 27)) &* 0x94d0_49bb_1331_11eb
        let phase = Double((bits ^ (bits >> 31)) & 0xffff) / 65535 * Double.pi * 2
        return sin(x / 7 + phase) * cos(z / 9 - phase) * cos(y / 8 + phase * 0.5)
    }
}

struct GenerationGeometry {
    var materials: [UInt32]
    var groundCells = 0
    var glassCells = 0
    var interiorCells = 0
}
