import Formats
import Foundation
import WorldModel

package enum SurfacePlacement {
    enum Soil {
        case farmland, soulSand, sand, ground, deadBush, witherRose, mangrove, netherPlant

        private static let dirtBlocks: Set<String> = [
            "minecraft:dirt", "minecraft:grass_block", "minecraft:podzol", "minecraft:coarse_dirt", "minecraft:mycelium", "minecraft:rooted_dirt",
            "minecraft:moss_block", "minecraft:mud", "minecraft:muddy_mangrove_roots",
        ]
        private static let terracotta: Set<String> = [
            "minecraft:terracotta", "minecraft:white_terracotta", "minecraft:orange_terracotta", "minecraft:magenta_terracotta",
            "minecraft:light_blue_terracotta", "minecraft:yellow_terracotta", "minecraft:lime_terracotta", "minecraft:pink_terracotta",
            "minecraft:gray_terracotta", "minecraft:light_gray_terracotta", "minecraft:cyan_terracotta", "minecraft:purple_terracotta",
            "minecraft:blue_terracotta", "minecraft:brown_terracotta", "minecraft:green_terracotta", "minecraft:red_terracotta", "minecraft:black_terracotta",
        ]

        var name: String {
            switch self {
            case .farmland: "farmland"
            case .soulSand: "soul sand"
            case .sand: "sand"
            case .ground: "dirt or farmland"
            case .deadBush: "dirt, sand or terracotta"
            case .witherRose: "dirt, farmland or Nether soil"
            case .mangrove: "dirt, farmland or clay"
            case .netherPlant: "dirt, farmland, nylium or soul soil"
            }
        }

        func accepts(_ name: String) -> Bool {
            switch self {
            case .farmland: name == "minecraft:farmland"
            case .soulSand: name == "minecraft:soul_sand"
            case .sand: ["minecraft:sand", "minecraft:red_sand", "minecraft:suspicious_sand"].contains(name)
            case .ground: name == "minecraft:farmland" || Self.dirtBlocks.contains(name)
            case .deadBush: Self.dirtBlocks.contains(name) || Self.terracotta.contains(name) || name == "minecraft:sand" || name == "minecraft:red_sand"
            case .witherRose: Soil.ground.accepts(name) || name == "minecraft:netherrack" || name == "minecraft:soul_sand" || name == "minecraft:soul_soil"
            case .mangrove: Soil.ground.accepts(name) || name == "minecraft:clay"
            case .netherPlant:
                Soil.ground.accepts(name) || name == "minecraft:crimson_nylium" || name == "minecraft:warped_nylium" || name == "minecraft:soul_soil"
            }
        }
    }

    static func plantSoil(_ state: BlockState) -> Soil? {
        switch state.name {
        case "minecraft:wheat", "minecraft:carrots", "minecraft:potatoes", "minecraft:beetroots", "minecraft:pumpkin_stem", "minecraft:melon_stem",
            "minecraft:torchflower_crop", "minecraft:attached_pumpkin_stem", "minecraft:attached_melon_stem":
            .farmland
        case "minecraft:pitcher_crop": state.properties["half"] != "upper" ? .farmland : nil
        case "minecraft:nether_wart": .soulSand
        case "minecraft:crimson_fungus", "minecraft:warped_fungus", "minecraft:crimson_roots", "minecraft:warped_roots", "minecraft:nether_sprouts":
            .netherPlant
        case "minecraft:sweet_berry_bush": .ground
        case "minecraft:dead_bush": .deadBush
        case "minecraft:wither_rose": .witherRose
        case "minecraft:mangrove_propagule": state.properties["hanging"] == "true" ? nil : .mangrove
        case "minecraft:oak_sapling", "minecraft:spruce_sapling", "minecraft:birch_sapling", "minecraft:jungle_sapling", "minecraft:acacia_sapling",
            "minecraft:dark_oak_sapling", "minecraft:cherry_sapling", "minecraft:dandelion", "minecraft:poppy", "minecraft:blue_orchid", "minecraft:allium",
            "minecraft:azure_bluet", "minecraft:red_tulip", "minecraft:orange_tulip", "minecraft:white_tulip", "minecraft:pink_tulip", "minecraft:oxeye_daisy",
            "minecraft:cornflower", "minecraft:lily_of_the_valley", "minecraft:torchflower", "minecraft:short_grass", "minecraft:fern":
            .ground
        case "minecraft:sunflower", "minecraft:lilac", "minecraft:rose_bush", "minecraft:peony", "minecraft:tall_grass", "minecraft:large_fern",
            "minecraft:pitcher_plant":
            state.properties["half"] != "upper" ? .ground : nil
        default: nil
        }
    }

    package static func canReplace(_ state: BlockState, with names: Set<String> = []) throws -> Bool {
        guard !names.contains(state.name), try BlockCatalog.shared.get().replaceable?.contains(state.name) == true else { return false }
        return state.name != "minecraft:snow" || state.properties["layers"] == "1"
    }

    package static func clearingReplacedPlants(
        _ input: RegionEdit, columns: [ColumnAddress: ChunkColumn],
        allowed: @Sendable (BlockPosition) -> Bool, check: @Sendable () throws -> Void = {}
    ) throws -> RegionEdit {
        guard let cells = input.cells else { return input }
        var selection = input.selection
        var extra: [BlockPosition: BlockPattern.Entry] = [:]
        for point in cells {
            try check()
            guard let column = columns[point.column] else { throw WorldError.invalid("The Paint preview reaches an unavailable column") }
            let old = column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? .air
            let target = input.pattern?.state(at: point, in: input.selection) ?? input.state
            guard try canReplace(old, with: [target.name]) else { continue }
            let records = (column.quarantined ?? []).filter { $0.folder == "region" && $0.path.last != "Entities" }
            guard !column.blockEntities.contains(where: { $0.position == point }),
                !records.contains(where: { $0.blockPosition == nil || $0.blockPosition == point })
            else {
                throw WorldError.invalid("The replaceable cell contains block data. Review it before painting")
            }
            guard let half = old.properties["half"], ["lower", "upper"].contains(half) else { continue }
            let other = point + SIMD3(0, half == "lower" ? 1 : -1, 0)
            guard !cells.contains(other) else { continue }
            guard allowed(other) else { throw WorldError.invalid("Keep both halves of the replaced plant inside the editable area") }
            let partner = column.sections[other.section]?.state(other.x & 15, other.y & 15, other.z & 15) ?? .air
            guard partner.name == old.name, partner.properties["half"] == (half == "lower" ? "upper" : "lower") else {
                throw WorldError.invalid("The replaced plant has an incomplete pair. Inspect or erase it before placing this block")
            }
            guard !column.blockEntities.contains(where: { $0.position == other }),
                !records.contains(where: { $0.blockPosition == nil || $0.blockPosition == other })
            else {
                throw WorldError.invalid("The replaced plant's other half contains block data. Review it before painting")
            }
            extra[other] = .init(state: FluidKind.of(partner) == 1 ? BlockState(name: "minecraft:water", properties: ["level": "0"]) : .air, weight: 1)
            selection = selection.union(BlockSelection(other, other))
        }
        guard !extra.isEmpty else { return input }
        let edit = try input.selecting(selection, shape: input.shape, cells: cells.union(extra.keys), thickness: input.thickness)
        var pattern = input.pattern ?? BlockPattern(entries: [.init(state: input.state, weight: 1)], seed: 0)
        var overrides = pattern.overrides ?? [:]
        for point in cells where overrides[point] == nil { overrides[point] = pattern.entry(at: point, in: input.selection) }
        overrides.merge(extra) { original, _ in original }
        pattern.overrides = overrides
        return try edit.settingPattern(pattern)
    }

    package struct Surface: Equatable, Sendable {
        package let normal: BlockDirection
        package let look: SIMD3<Double>
        package let upper: Bool
        package init(normal: BlockDirection, heading: BlockDirection = .north, upper: Bool = false, look: SIMD3<Double>? = nil) {
            self.normal = normal
            self.look = look ?? SIMD3<Double>(heading.vector)
            self.upper = upper
        }
        package var heading: BlockDirection {
            if abs(look.x) > abs(look.z) {
                return look.x > 0 ? .east : .west
            }
            return look.z > 0 ? .south : .north
        }
        package var direction: BlockDirection {
            if abs(look.y) > max(abs(look.x), abs(look.z)) {
                return look.y > 0 ? .up : .down
            }
            return heading
        }
        package var vertical: BlockDirection { look.y > 0 ? .up : .down }
        package var rotation: Int {
            guard look.x.isFinite, look.z.isFinite else { return 0 }
            let degreesPerStep = 22.5
            let rotationStepMask = 15
            let steps = (atan2(-look.x, look.z) * 180 / Double.pi + 180) / degreesPerStep
            return Int(floor(steps + 0.5)) & rotationStepMask
        }
        package static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.normal == rhs.normal && lhs.upper == rhs.upper && lhs.heading == rhs.heading && lhs.direction == rhs.direction && lhs.rotation == rhs.rotation
                && (lhs.normal == .up || lhs.normal == .down || lhs.vertical == rhs.vertical)
        }
    }

    private enum Facing: Equatable {
        case surface, intoSurface, look, awayFromLook, heading, awayFromHeading, clockwiseHeading, hopper, attached, bell
    }
    private static let facing: [String: Facing] = {
        let groups: [(Facing, [String])] = [
            (
                .surface,
                [
                    "amethyst_cluster", "end_rod", "lightning_rod", "shulker_box", "wall_torch", "redstone_wall_torch", "wall_sign", "wall_hanging_sign",
                    "wall_banner", "wall_skull", "wither_wall_skull", "player_wall_head", "piglinwallskull", "ladder", "coral_wall_fan", "base_coral_wall_fan",
                    "trip_wire_hook",
                ]
            ),
            (.intoSurface, ["cocoa"]), (.look, ["observer"]),
            (.awayFromLook, ["piston_base", "dispenser", "dropper", "barrel", "command"]),
            (
                .heading,
                [
                    "stair", "weathering_copper_stair", "door", "weathering_copper_door", "bed", "fence_gate", "campfire", "big_dripleaf_stem",
                    "calibrated_sculk_sensor", "decorated_pot",
                ]
            ),
            (
                .awayFromHeading,
                [
                    "chest", "trapped_chest", "ender_chest", "furnace", "blast_furnace", "smoker", "beehive", "loom", "lectern", "stonecutter",
                    "carved_pumpkin", "jack_o_lantern", "glazed_terracotta", "chiseled_book_shelf", "repeater", "comparator", "end_portal_frame",
                    "small_dripleaf", "big_dripleaf", "vault",
                ]
            ),
            (.clockwiseHeading, ["anvil"]), (.hopper, ["hopper"]), (.attached, ["button", "lever", "grindstone"]), (.bell, ["bell"]),
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { rule, types in types.map { ("minecraft:" + $0, rule) } })
    }()

    package static func state(_ identifier: String, on surface: Surface? = nil) throws -> BlockState {
        let catalog = try BlockCatalog.shared.get()
        let explicit = try BlockState(identifier: identifier)
        var original = try catalog.state(identifier)
        if ["minecraft:leaves", "minecraft:cherry_leaves", "minecraft:mangrove_leaves"].contains(catalog.blocks[original.name]?.type ?? ""),
            explicit.properties["persistent"] == nil
        {
            var properties = original.properties
            properties["persistent"] = "true"
            original = BlockState(name: original.name, properties: properties)
        }
        guard let surface else { return original }
        guard surface.look.x.isFinite, surface.look.y.isFinite, surface.look.z.isFinite else {
            throw WorldError.invalid("Placement needs a valid look direction")
        }
        let normal = surface.normal
        let horizontal = normal != .up && normal != .down
        var name = original.name
        let mount = horizontal ? "wall" : normal == .up ? "floor" : "ceiling"
        if let variants = catalog.blocks[name]?.variants {
            guard let variant = variants[mount] else { throw WorldError.invalid("This block cannot attach to the selected surface") }
            name = variant
        }
        guard let definition = catalog.blocks[name] else { return original }
        let type = definition.type ?? ""
        if facing[type] == .intoSurface, !horizontal { throw WorldError.invalid("This block attaches to a wall") }
        var values = definition.defaults
        for (key, value) in original.properties where definition.properties[key]?.contains(value) == true { values[key] = value }
        func set(_ key: String, _ value: String) {
            if explicit.properties[key] == nil, definition.properties[key]?.contains(value) == true { values[key] = value }
        }
        let direction: BlockDirection
        switch facing[type] {
        case .surface: direction = normal
        case .intoSurface: direction = normal.opposite
        case .look: direction = surface.direction
        case .awayFromLook: direction = surface.direction.opposite
        case .heading: direction = surface.heading
        case .awayFromHeading: direction = surface.heading.opposite
        case .clockwiseHeading: direction = BlockDirection(rawValue: BlockTransform(axis: .y, mirror: false).direction(surface.heading.rawValue))!
        case .hopper: direction = horizontal ? normal.opposite : .down
        case .attached: direction = horizontal ? normal : surface.heading
        case .bell: direction = horizontal ? normal.opposite : surface.heading
        case nil: direction = definition.properties["facing"]?.contains("up") == true ? normal : horizontal ? normal : surface.heading.opposite
        }
        set("facing", direction.rawValue)
        set("axis", normal == .up || normal == .down ? "y" : normal == .east || normal == .west ? "x" : "z")
        set("face", normal == .up ? "floor" : normal == .down ? "ceiling" : "wall")
        set("attachment", normal == .up ? "floor" : normal == .down ? "ceiling" : "single_wall")
        set("hanging", normal == .down ? "true" : "false")
        let top = normal == .down || horizontal && surface.upper
        set("half", top ? "top" : "bottom")
        if definition.properties["type"]?.contains("double") == true { set("type", top ? "top" : "bottom") }
        let skull = ["minecraft:skull", "minecraft:player_head", "minecraft:wither_skull"].contains(type)
        set("rotation", String((surface.rotation + (skull ? 8 : 0)) & 15))
        if ["minecraft:rail", "minecraft:powered_rail", "minecraft:detector_rail"].contains(type) {
            set("shape", surface.heading == .east || surface.heading == .west ? "east_west" : "north_south")
        }
        if type == "minecraft:pointed_dripstone" {
            set("vertical_direction", horizontal ? surface.vertical.opposite.rawValue : normal.rawValue)
        }
        if type == "minecraft:crafter" {
            let front = surface.direction.opposite
            let top = front == .down ? surface.heading.opposite : front == .up ? surface.heading : .up
            set("orientation", front.rawValue + "_" + top.rawValue)
        }
        if ["minecraft:vine", "minecraft:glow_lichen", "minecraft:sculk_vein", "minecraft:multiface", "minecraft:resin_clump"].contains(type) {
            for direction in BlockDirection.allCases { set(direction.rawValue, direction == normal.opposite ? "true" : "false") }
        }
        return BlockState(name: name, properties: values)
    }

}
