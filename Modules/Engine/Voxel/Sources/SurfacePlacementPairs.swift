import Formats
import WorldModel

extension SurfacePlacement {
    private static let verticalPairs: Set<String> = [
        "minecraft:door", "minecraft:weathering_copper_door", "minecraft:double_plant", "minecraft:tall_flower", "minecraft:tall_seagrass",
        "minecraft:small_dripleaf",
    ]

    package static func addingPairs(
        to input: RegionEdit, allowed: @Sendable (BlockPosition) -> Bool = { _ in true },
        check: @Sendable () throws -> Void = {}
    ) throws -> RegionEdit {
        let catalog = try BlockCatalog.shared.get()
        func isPaired(_ state: BlockState) -> Bool {
            let type = catalog.blocks[state.name]?.type ?? ""
            return verticalPairs.contains(type) || type == "minecraft:bed"
                || type == "minecraft:pitcher_crop" && (Int(state.properties["age"] ?? "0") ?? 0) >= 3
        }
        guard
            isPaired(input.state) || input.pattern?.entries.contains(where: { isPaired($0.state) }) == true
                || input.pattern?.overrides?.values.contains(where: { isPaired($0.state) }) == true
        else { return input }
        guard input.changesBlocks, input.clipboard == nil, input.materialReplacement == nil, input.shape == .box, let anchors = input.cells,
            input.pairedPlacement.isEmpty
        else { throw WorldError.invalid("Paired placement needs a plain Paint stroke") }
        try input.selection.validateEdit()
        var selection = input.selection
        var states: [BlockPosition: BlockPattern.Entry] = [:]
        var pairs: [BlockPosition: BlockPosition] = [:]
        let requests = try anchors.map { point in
            try check()
            guard input.selection.contains(point), allowed(point) else { throw WorldError.invalid("Keep both halves inside the editable area") }
            let choice = input.pattern?.entry(at: point, in: input.selection) ?? .init(state: input.state, weight: 1)
            let partner = try companion(of: choice.state, at: point, catalog: catalog)
            let offset = partner.map { SIMD3($0.0.x - point.x, $0.0.y - point.y, $0.0.z - point.z) } ?? .zero
            return (point: point, choice: choice, partner: partner, order: point.x * offset.x + point.y * offset.y + point.z * offset.z)
        }.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            if $0.point.x != $1.point.x { return $0.point.x < $1.point.x }
            if $0.point.y != $1.point.y { return $0.point.y < $1.point.y }
            return $0.point.z < $1.point.z
        }
        let indices = Dictionary(uniqueKeysWithValues: requests.enumerated().map { ($0.element.point, $0.offset) })
        let overlap = WorldError.invalid("Paired blocks conflict in this stroke; no blocks were changed")
        for request in requests {
            try check()
            let (point, choice, partner, _) = request
            if let existing = states[point] {
                guard existing.retainsWater == choice.retainsWater,
                    existing.state == choice.state || existing.state == partner?.1
                else { throw overlap }
                continue
            }
            states[point] = choice
            guard let (other, partner) = partner else { continue }
            guard allowed(other) else { throw WorldError.invalid("Keep both halves inside the editable area") }
            if let index = indices[other] {
                let requested = requests[index]
                guard requested.choice.retainsWater == choice.retainsWater,
                    requested.choice.state == partner || requested.partner?.1 == partner
                else { throw overlap }
            }
            guard states[other] == nil else { throw overlap }
            pairs[point] = other
            states[other] = .init(state: partner, weight: 1, retainsWater: choice.retainsWater)
            selection = selection.union(BlockSelection(other, other))
        }
        guard !pairs.isEmpty else { return input }
        let edit = try input.selecting(selection, shape: input.shape, cells: Set(states.keys), thickness: input.thickness)
        var pattern = input.pattern ?? BlockPattern(entries: [.init(state: input.state, weight: 1)], seed: 0)
        pattern.overrides = states
        return try edit.placingPairs(pairs, pattern: pattern)
    }

    package static func validatePairs(
        in column: ChunkColumn, edit: RegionEdit, registry: JavaBlockRegistry.Schema,
        check: @Sendable () throws -> Void = {}
    ) throws {
        let catalog = try BlockCatalog.shared.get()
        let objects = Dictionary(uniqueKeysWithValues: column.blockEntities.map { ($0.position, $0) })
        let records = (column.quarantined ?? []).filter { $0.folder == "region" && $0.path.last != "Entities" }
        let unknown = records.contains { $0.blockPosition == nil }
        let protected = Set(records.compactMap(\.blockPosition))
        for (anchor, other) in edit.pairedPlacement {
            try check()
            guard edit.selection.contains(anchor), edit.selection.contains(other),
                edit.cells?.contains(anchor) == true, edit.cells?.contains(other) == true
            else {
                throw WorldError.invalid("Both halves must be included in the Paint preview")
            }
            let state = edit.pattern?.state(at: anchor, in: edit.selection) ?? edit.state
            guard let expected = try companion(of: state, at: anchor, catalog: catalog), expected.0 == other,
                edit.pattern?.state(at: other, in: edit.selection) == expected.1
            else {
                throw WorldError.invalid("The paired block states do not match")
            }
            for point in [anchor, other] where point.column == column.address {
                let target = edit.pattern?.state(at: point, in: edit.selection) ?? edit.state
                if let reason = registry.restriction(target) { throw WorldError.invalid(reason) }
                guard !unknown, !protected.contains(point) else {
                    throw WorldError.invalid("A quarantined block record may occupy this position. Review it in Issues before placing both halves")
                }
                let old = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
                guard edit.matching == nil || edit.matching == old, edit.predicate.matches(old, at: point, object: objects[point]) else {
                    throw WorldError.invalid("The Paint filter must accept both halves; no blocks were changed")
                }
                guard objects[point] == nil else {
                    throw WorldError.invalid("Paired placement cannot overwrite block data. Move or erase the existing block first")
                }
                let aquatic = target.name == "minecraft:tall_seagrass"
                let sameHalf = old.name == target.name && old.properties["half"] != nil && old.properties["half"] == target.properties["half"]
                let knownSource = registry.definitions?[old.name] != nil && registry.restriction(old) == nil
                let sourceWater =
                    knownSource
                    && (old.name == "minecraft:water" && (old.properties["level"] ?? "0") == "0"
                        || old.name == "minecraft:seagrass" || old.name == "minecraft:tall_seagrass" && sameHalf)
                guard !aquatic || sourceWater else {
                    throw WorldError.invalid("Both halves of tall seagrass need known source water; no blocks were changed")
                }
                guard
                    try point != other || old.isAir || canReplace(old, with: [target.name]) || knownSource && sameHalf
                        || sourceWater && (aquatic || target.properties["waterlogged"] != nil)
                else {
                    throw WorldError.invalid("The second half needs an empty cell; no blocks were changed")
                }
                if target.name == "minecraft:pitcher_crop", target.properties["half"] == "lower" {
                    let below = point + BlockDirection.down.vector
                    let soil = column.sections[below.section]?.state(below.x & 15, below.y & 15, below.z & 15) ?? .air
                    guard soil.name == "minecraft:farmland" else {
                        throw WorldError.invalid("A mature pitcher crop needs known farmland; no blocks were changed")
                    }
                }
            }
        }
    }

    private static func companion(of state: BlockState, at point: BlockPosition, catalog: BlockCatalog) throws -> (BlockPosition, BlockState)? {
        let type = catalog.blocks[state.name]?.type
        var properties = state.properties
        let offset: SIMD3<Int>
        if verticalPairs.contains(type ?? "") || type == "minecraft:pitcher_crop" && (Int(properties["age"] ?? "0") ?? 0) >= 3 {
            guard let half = properties["half"], ["lower", "upper"].contains(half) else { throw WorldError.invalid("A paired block needs a valid half") }
            offset = SIMD3(0, half == "lower" ? 1 : -1, 0)
            properties["half"] = half == "lower" ? "upper" : "lower"
        } else if type == "minecraft:bed" {
            guard let part = properties["part"], ["foot", "head"].contains(part),
                let facing = properties["facing"].flatMap(BlockDirection.init(rawValue:)), facing != .up, facing != .down
            else {
                throw WorldError.invalid("A bed needs a valid part and horizontal facing")
            }
            offset = (part == "foot" ? facing : facing.opposite).vector
            properties["part"] = part == "foot" ? "head" : "foot"
        } else {
            return nil
        }
        return (point + offset, BlockState(name: state.name, properties: properties))
    }
}
