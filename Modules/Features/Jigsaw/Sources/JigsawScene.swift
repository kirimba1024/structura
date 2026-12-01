import Formats
import Foundation
import JigsawCore
import Voxel
import WorldModel

package struct JigsawScene: Sendable {
    package struct Connection: Equatable, Identifiable, Sendable {
        package let link: JigsawAssembly.Connection
        package let start: BlockPosition
        package let end: BlockPosition
        package let joined: Bool
        package var id: String { link.id }
    }

    package let blocks: BlockClipboard
    package let origin: BlockPosition
    package let connections: [Connection]
    package let parts: [JigsawAssembly.PartBounds]

    private init(
        blocks: BlockClipboard, origin: BlockPosition, assembly: JigsawAssembly, project: JigsawProject,
        check: @Sendable () throws -> Void
    ) throws {
        self.blocks = blocks
        self.origin = origin
        parts = assembly.partBounds(in: project)
        var connections: [Connection] = []
        connections.reserveCapacity(assembly.connections.count)
        for link in assembly.connections {
            try check()
            guard let (start, end) = assembly.endpoints(link) else {
                throw WorldError.invalid("An assembly connection refers to an unavailable part")
            }
            connections.append(Connection(link: link, start: start, end: end, joined: assembly.joined(link, in: project)))
        }
        self.connections = connections
    }

    private static func decode(_ data: Data) throws -> BlockClipboard {
        var reader = NBTReader(data.starts(with: [0x1f, 0x8b]) ? try Inflater.decode(data, limit: 128 << 20) : data)
        let loaded = try reader.readStructure()
        return try StructureFormat.read(loaded.root, blocks: loaded.blocks)
    }

    package static func prepare(_ project: JigsawProject, check: @Sendable () throws -> Void = {}) throws -> Self {
        try check()
        guard let assembly = project.assembly else { throw WorldError.invalid("This pack needs a generated assembly") }
        try assembly.verified(in: project)
        if let rendered = assembly.rendered { return try editedRender(rendered, assembly: assembly, project: project, check: check) }
        guard assembly.isCurrent(in: project) else { throw WorldError.invalid("The saved layout does not match its source templates") }
        let bounds = try assembly.bounds(in: project)
        let work = assembly.instances.reduce(0) { $0 + (assembly.bounds(of: $1, in: project)?.volume ?? 0) }
        guard work <= 64 << 20 else { throw WorldError.invalid("The assembly exceeds its 64-million-cell preparation budget") }
        var composer = SceneComposer(bounds: bounds)
        var decoded: [String: BlockClipboard] = [:]
        var rotated: [String: BlockClipboard] = [:]
        for instance in assembly.instances {
            try check()
            guard let part = project.parts.first(where: { $0.id == instance.part }), let area = assembly.bounds(of: instance, in: project) else {
                throw WorldError.invalid("The assembly source is unavailable")
            }
            let key = instance.part + ":\(instance.turns)"
            let blocks: BlockClipboard
            if let cached = rotated[key] {
                blocks = cached
            } else {
                let original: BlockClipboard
                if let cached = decoded[part.id] {
                    original = cached
                } else {
                    original = try decode(part.template)
                    if decoded.count >= 4 { decoded.removeAll(keepingCapacity: true) }
                    decoded[part.id] = original
                }
                let transform = BlockTransform(orientation: .identity.rotated(around: .y, quarters: instance.turns))
                let turned = try original.transformed(transform, check: check)
                var indices = turned.indices
                var palette = turned.palette
                var ports = Set<BlockPosition>()
                for connector in part.connectors {
                    let local = instance.world(connector.point) - area.lower
                    guard (0..<turned.size.x).contains(local.x), (0..<turned.size.y).contains(local.y), (0..<turned.size.z).contains(local.z) else {
                        throw WorldError.invalid("An assembly connector extends beyond its source template")
                    }
                    let state = try transform.state(JigsawFinalState.parse(connector.finalState))
                    let paletteIndex: Int
                    if let index = palette.firstIndex(of: state) {
                        paletteIndex = index
                    } else {
                        guard palette.count < 65536 else { throw WorldError.invalid("The assembly palette exceeds 65536 states") }
                        paletteIndex = palette.count
                        palette.append(state)
                    }
                    indices[local.x + local.z * turned.size.x + local.y * turned.size.x * turned.size.z] = UInt32(paletteIndex)
                    ports.insert(local)
                }
                blocks = BlockClipboard(
                    dataVersion: turned.dataVersion, size: turned.size, palette: palette, indices: indices,
                    objects: turned.objects.filter { !ports.contains($0.position) }, entities: turned.entities)
                if rotated.count >= 4 { rotated.removeAll(keepingCapacity: true) }
                rotated[key] = blocks
            }
            try composer.place(blocks, at: area.lower, copyEntities: true, check: check)
        }
        return try Self(blocks: composer.finish(), origin: bounds.lower, assembly: assembly, project: project, check: check)
    }

    private static func editedRender(
        _ rendered: JigsawAssembly.Rendered, assembly: JigsawAssembly, project: JigsawProject,
        check: @Sendable () throws -> Void
    ) throws -> Self {
        var baseline = JigsawAssembly(instances: rendered.instances, sourceFingerprints: rendered.sourceFingerprints)
        baseline.sourceDimensions = rendered.sourceDimensions
        let originalBounds = try baseline.bounds(in: project)
        let original = try decode(rendered.template)
        guard original.size == originalBounds.dimensions else { throw WorldError.invalid("The saved assembly geometry has different bounds") }
        let previous = Dictionary(uniqueKeysWithValues: rendered.instances.map { ($0.id, $0) })
        let current = Dictionary(uniqueKeysWithValues: assembly.instances.map { ($0.id, $0) })
        let changed = Set(
            assembly.instances.filter {
                previous[$0.id] != $0 || assembly.sourceFingerprints[$0.part] != rendered.sourceFingerprints[$0.part]
            }.map(\.id)
        ).union(previous.keys.filter { current[$0] == nil })
        if changed.isEmpty { return try Self(blocks: original, origin: originalBounds.lower, assembly: assembly, project: project, check: check) }
        let removed = rendered.instances.filter { changed.contains($0.id) }.compactMap { baseline.bounds(of: $0, in: project) }
        for instance in rendered.instances where changed.contains(instance.id) {
            guard let area = baseline.bounds(of: instance, in: project) else { continue }
            guard
                !rendered.instances.contains(where: { other in
                    other.id != instance.id
                        && baseline.bounds(of: other, in: project).map {
                            $0.lower.x <= area.upper.x && $0.upper.x >= area.lower.x && $0.lower.y <= area.upper.y && $0.upper.y >= area.lower.y
                                && $0.lower.z <= area.upper.z && $0.upper.z >= area.lower.z
                        } == true
                })
            else { throw WorldError.invalid("The saved layout changes overlapping parts; its original shared geometry cannot be reconstructed safely") }
        }
        let work =
            removed.reduce(0) { $0 + $1.volume }
            + assembly.instances.filter { changed.contains($0.id) }.reduce(0) { $0 + (assembly.bounds(of: $1, in: project)?.volume ?? 0) }
        guard work <= 64 << 20 else { throw WorldError.invalid("The saved layout exceeds its 64-million-cell preparation budget") }
        var indices = original.indices
        for area in removed {
            let local = BlockSelection(area.lower - originalBounds.lower, area.upper - originalBounds.lower)
            for y in local.lower.y...local.upper.y {
                for z in local.lower.z...local.upper.z {
                    try check()
                    let start = local.lower.x + z * original.size.x + y * original.size.x * original.size.z
                    for x in 0..<local.dimensions.x { indices[start + x] = BlockClipboard.omitted }
                }
            }
        }
        let objects = original.objects.filter { object in !removed.contains { $0.contains(object.position + originalBounds.lower) } }
        let entities = try (original.entities ?? []).filter { node in
            let point = try EntityTree.block(node) + originalBounds.lower
            return !removed.contains { $0.contains(point) }
        }
        let remaining = BlockClipboard(
            dataVersion: original.dataVersion, size: original.size, palette: original.palette,
            indices: indices, objects: objects, entities: entities.isEmpty ? nil : entities)
        let bounds = try assembly.bounds(in: project)
        var composer = SceneComposer(bounds: bounds)
        try composer.place(remaining, at: originalBounds.lower, check: check)
        for instance in assembly.instances where changed.contains(instance.id) {
            try check()
            guard let destination = assembly.bounds(of: instance, in: project) else { throw WorldError.invalid("The moved source is unavailable") }
            if let old = previous[instance.id], old.part == instance.part,
                rendered.sourceFingerprints[instance.part] == assembly.sourceFingerprints[instance.part],
                let area = baseline.bounds(of: old, in: project)
            {
                let local = BlockSelection(area.lower - originalBounds.lower, area.upper - originalBounds.lower)
                let piece = try crop(original, to: local, check: check)
                let transform = BlockTransform(orientation: .identity.rotated(around: .y, quarters: instance.turns - old.turns))
                try composer.place(piece.transformed(transform, check: check), at: destination.lower, check: check)
            } else {
                var source = project
                var one = assembly
                one.instances = [instance]
                one.connections = []
                one.rendered = nil
                source.assembly = one
                let piece = try prepare(source, check: check)
                try composer.place(piece.blocks, at: piece.origin, copyEntities: true, check: check)
            }
        }
        return try Self(blocks: composer.finish(), origin: bounds.lower, assembly: assembly, project: project, check: check)
    }

    private static func crop(_ blocks: BlockClipboard, to area: BlockSelection, check: @Sendable () throws -> Void) throws -> BlockClipboard {
        var indices: [UInt32] = []
        indices.reserveCapacity(area.volume)
        for y in area.lower.y...area.upper.y {
            for z in area.lower.z...area.upper.z {
                try check()
                let start = area.lower.x + z * blocks.size.x + y * blocks.size.x * blocks.size.z
                indices.append(contentsOf: blocks.indices[start..<(start + area.dimensions.x)])
            }
        }
        let objects = try blocks.objects.filter { area.contains($0.position) }.map {
            try $0.translated(by: .zero - area.lower, dataVersion: blocks.dataVersion)
        }
        let entities = try (blocks.entities ?? []).filter { try area.contains(EntityTree.block($0)) }
        let moved = try EntityTree.translated(entities, by: -area.lower.vector, dataVersion: blocks.dataVersion)
        return BlockClipboard(
            dataVersion: blocks.dataVersion, size: area.dimensions, palette: blocks.palette, indices: indices,
            objects: objects, entities: moved.isEmpty ? nil : moved)
    }
}

private struct SceneComposer {
    let bounds: BlockSelection
    var indices: [UInt32]
    var palette: [BlockState] = []
    var lookup: [BlockState: UInt32] = [:]
    var objects: [BlockPosition: BlockEntity] = [:]
    var entities: [NBT] = []

    init(bounds: BlockSelection) {
        self.bounds = bounds
        indices = [UInt32](repeating: BlockClipboard.omitted, count: bounds.volume)
    }

    mutating func place(_ blocks: BlockClipboard, at origin: BlockPosition, copyEntities: Bool = false, check: @Sendable () throws -> Void) throws {
        let size = bounds.dimensions
        let offset = origin - bounds.lower
        var remap: [UInt32] = []
        for state in blocks.palette {
            if state.isOmitted || state.name == "minecraft:structure_void" {
                remap.append(BlockClipboard.omitted)
                continue
            }
            if lookup[state] == nil {
                guard palette.count < 65536 else { throw WorldError.invalid("The assembly palette exceeds 65536 states") }
                lookup[state] = UInt32(palette.count)
                palette.append(state)
            }
            remap.append(lookup[state]!)
        }
        for (index, raw) in blocks.indices.enumerated() where raw != BlockClipboard.omitted {
            if index & 4095 == 0 { try check() }
            let local = BlockPosition(x: index % blocks.size.x, y: index / (blocks.size.x * blocks.size.z), z: index / blocks.size.x % blocks.size.z)
            let target = local + offset
            guard target.x >= 0, target.y >= 0, target.z >= 0, target.x < size.x, target.y < size.y, target.z < size.z else { continue }
            let mapped = remap[Int(raw)]
            if mapped == BlockClipboard.omitted { continue }
            indices[target.x + target.z * size.x + target.y * size.x * size.z] = mapped
            objects[target] = nil
        }
        for object in blocks.objects where bounds.contains(object.position + origin) {
            let moved = try object.translated(by: offset, dataVersion: blocks.dataVersion)
            objects[moved.position] = moved
        }
        let moved = try EntityTree.translated(blocks.entities ?? [], by: offset.vector, copy: copyEntities, dataVersion: blocks.dataVersion)
        let localBounds = BlockSelection(.zero, BlockPosition(x: size.x - 1, y: size.y - 1, z: size.z - 1))
        entities += try moved.filter { try localBounds.contains(EntityTree.block($0)) }
        guard entities.count <= BlockClipboard.objectLimit else { throw WorldError.invalid("The assembly contains too many entities") }
    }

    func finish() throws -> BlockClipboard {
        let value = BlockClipboard(
            dataVersion: JigsawProfile.dataVersion, size: bounds.dimensions, palette: palette.isEmpty ? [.air] : palette, indices: indices,
            objects: objects.keys.sorted { ($0.y, $0.z, $0.x) < ($1.y, $1.z, $1.x) }.compactMap { objects[$0] },
            entities: entities.isEmpty ? nil : entities)
        try value.validate()
        return value
    }
}
