import Formats
import WorldModel

enum PlantSupportRule {
    case soil(SurfacePlacement.Soil)
    case upperHalf, hangingPropagule
    case attachedStem(fruit: String, stem: String)
    case cactus, cane, seagrass, seaPickle, lilyPad, mushroom
    case smallDripleaf, bamboo, ceilingAttachment
    case floorAttachment(center: Bool)
    case faceAttachment(defaultFacing: BlockDirection)
    case multiface, vine
    case growing(BlockDirection, String, String)
    case bigDripleaf(stem: Bool)
    case cocoa
    case chorusStem, chorusFlower
    case pointedDripstone(BlockDirection)

    private static let coralAttachments: [String: Self] = {
        var attachments: [String: Self] = [:]
        for family in ["tube", "brain", "bubble", "fire", "horn"] {
            for prefix in ["", "dead_"] {
                let name = "minecraft:\(prefix)\(family)_coral"
                attachments[name] = .floorAttachment(center: false)
                attachments[name + "_fan"] = .floorAttachment(center: false)
                attachments[name + "_wall_fan"] = .faceAttachment(defaultFacing: .north)
            }
        }
        return attachments
    }()

    init?(_ plant: BlockState) {
        switch plant.name {
        case "minecraft:attached_pumpkin_stem": self = .attachedStem(fruit: "minecraft:pumpkin", stem: "minecraft:pumpkin_stem")
        case "minecraft:attached_melon_stem": self = .attachedStem(fruit: "minecraft:melon", stem: "minecraft:melon_stem")
        case "minecraft:cactus": self = .cactus
        case "minecraft:sugar_cane": self = .cane
        case "minecraft:seagrass": self = .seagrass
        case "minecraft:tall_seagrass": self = plant.properties["half"] == "upper" ? .upperHalf : .seagrass
        case "minecraft:sea_pickle": self = .seaPickle
        case "minecraft:kelp", "minecraft:kelp_plant": self = .growing(.up, "minecraft:kelp", "minecraft:kelp_plant")
        case "minecraft:lily_pad": self = .lilyPad
        case "minecraft:brown_mushroom", "minecraft:red_mushroom": self = .mushroom
        case "minecraft:small_dripleaf": self = plant.properties["half"] == "upper" ? .upperHalf : .smallDripleaf
        case "minecraft:bamboo", "minecraft:bamboo_sapling": self = .bamboo
        case "minecraft:glow_lichen", "minecraft:sculk_vein": self = .multiface
        case "minecraft:vine": self = .vine
        case "minecraft:twisting_vines", "minecraft:twisting_vines_plant": self = .growing(.up, "minecraft:twisting_vines", "minecraft:twisting_vines_plant")
        case "minecraft:weeping_vines", "minecraft:weeping_vines_plant": self = .growing(.down, "minecraft:weeping_vines", "minecraft:weeping_vines_plant")
        case "minecraft:cave_vines", "minecraft:cave_vines_plant": self = .growing(.down, "minecraft:cave_vines", "minecraft:cave_vines_plant")
        case "minecraft:big_dripleaf": self = .bigDripleaf(stem: false)
        case "minecraft:big_dripleaf_stem": self = .bigDripleaf(stem: true)
        case "minecraft:cocoa": self = .cocoa
        case ChorusSupport.stem: self = .chorusStem
        case ChorusSupport.flower: self = .chorusFlower
        case PointedDripstone.name: self = .pointedDripstone(PointedDripstone.direction(of: plant))
        case "minecraft:torch", "minecraft:soul_torch", "minecraft:redstone_torch": self = .floorAttachment(center: true)
        case "minecraft:wall_torch", "minecraft:soul_wall_torch", "minecraft:redstone_wall_torch": self = .faceAttachment(defaultFacing: .north)
        case "minecraft:small_amethyst_bud", "minecraft:medium_amethyst_bud", "minecraft:large_amethyst_bud", "minecraft:amethyst_cluster":
            self = .faceAttachment(defaultFacing: .up)
        case "minecraft:lantern", "minecraft:soul_lantern":
            self = plant.properties["hanging"] == "true" ? .ceilingAttachment : .floorAttachment(center: true)
        case "minecraft:hanging_roots": self = .ceilingAttachment
        case "minecraft:mangrove_propagule" where plant.properties["hanging"] == "true": self = .hangingPropagule
        default:
            if let coral = Self.coralAttachments[plant.name] {
                self = coral
            } else if let soil = SurfacePlacement.plantSoil(plant) {
                self = .soil(soil)
            } else if plant.properties["half"] == "upper" {
                var properties = plant.properties
                properties["half"] = "lower"
                guard SurfacePlacement.plantSoil(BlockState(name: plant.name, properties: properties)) != nil else { return nil }
                self = .upperHalf
            } else {
                return nil
            }
        }
    }

    private func facing(_ plant: BlockState, fallback: BlockDirection = .north) -> BlockDirection {
        BlockDirection(rawValue: plant.properties["facing"] ?? fallback.rawValue) ?? fallback
    }

    func dependencies(of plant: BlockState, at point: BlockPosition, stateAt: (BlockPosition) -> BlockState? = { _ in nil }) -> [BlockPosition] {
        switch self {
        case .hangingPropagule, .ceilingAttachment: [point + BlockDirection.up.vector]
        case .faceAttachment(let fallback): [point + facing(plant, fallback: fallback).opposite.vector]
        case .attachedStem: [point + BlockDirection.down.vector, point + facing(plant).vector]
        case .cactus: [point + BlockDirection.down.vector] + BlockDirection.faces.filter { $0 != .down }.map { point + $0.vector }
        case .cane: [point + BlockDirection.down.vector] + BlockDirection.horizontal.map { point + BlockDirection.down.vector + $0.vector }
        case .multiface: BlockDirection.faces.filter { plant.properties[$0.rawValue] == "true" }.map { point + $0.vector }
        case .vine: [point + BlockDirection.up.vector] + BlockDirection.horizontal.filter { plant.properties[$0.rawValue] == "true" }.map { point + $0.vector }
        case .growing(let direction, let head, let body):
            if plant.name == body || [head, body].contains(stateAt(point + direction.vector)?.name ?? "") {
                [point + direction.opposite.vector, point + direction.vector]
            } else {
                [point + direction.opposite.vector]
            }
        case .bigDripleaf(let stem): [point + BlockDirection.down.vector] + (stem ? [point + BlockDirection.up.vector] : [])
        case .cocoa: [point + facing(plant).vector]
        case .chorusStem:
            [point + BlockDirection.down.vector, point + BlockDirection.up.vector]
                + BlockDirection.horizontal.flatMap { [point + $0.vector, point + $0.vector + BlockDirection.down.vector] }
        case .chorusFlower: [point + BlockDirection.down.vector] + BlockDirection.horizontal.map { point + $0.vector }
        case .pointedDripstone(let direction): [point + direction.opposite.vector, point + direction.vector]
        default: [point + BlockDirection.down.vector]
        }
    }

    func correction(
        for plant: BlockState, at point: BlockPosition, dataVersion: Int, changedUpperHalf: BlockPosition?, growthChanged: (BlockPosition) -> Bool,
        read: (BlockPosition) throws -> BlockState
    ) throws -> BlockState? {
        func removed() throws -> BlockState {
            try SurfacePlacement.waterState(.init(state: .air, retainsWater: true), replacing: plant, dataVersion: dataVersion)
        }
        if let changedUpperHalf {
            let upper = try read(changedUpperHalf)
            if upper.name != plant.name || upper.properties["half"] != "upper" { return try removed() }
        }
        switch self {
        case .multiface, .vine:
            return try attachment(for: plant, at: point, dataVersion: dataVersion, read: read)
        default: break
        }
        let support = dependencies(of: plant, at: point)[0]
        let soil = try read(support)
        let accepts: Bool
        switch self {
        case .soil(let required): accepts = required.accepts(soil.name)
        case .upperHalf: accepts = soil.name == plant.name && soil.properties["half"] == "lower"
        case .hangingPropagule: accepts = soil.name == "minecraft:mangrove_leaves"
        case .attachedStem(let fruit, let stem):
            guard SurfacePlacement.Soil.farmland.accepts(soil.name) else { return try removed() }
            guard try read(point + facing(plant).vector).name != fruit else { return nil }
            return BlockState(name: stem, properties: ["age": "7"])
        case .cactus:
            accepts = try cactusSupported(soil, at: point, dataVersion: dataVersion, read: read)
        case .cane:
            accepts = try caneSupported(soil, at: support, read: read)
        case .seagrass:
            accepts = try soil.name != "minecraft:magma_block" && JavaBlockSupport.supports(soil, face: .up, dataVersion: dataVersion)
        case .seaPickle:
            accepts = try JavaBlockSupport.supportsSeaPickles(soil, dataVersion: dataVersion)
        case .lilyPad:
            accepts =
                (FluidKind.of(soil) == 1 && (soil.name != "minecraft:water" || soil.properties["level", default: "0"] == "0"))
                || soil.name == "minecraft:ice" || soil.name == "minecraft:frosted_ice"
        case .mushroom:
            accepts =
                try ["minecraft:mycelium", "minecraft:podzol", "minecraft:crimson_nylium", "minecraft:warped_nylium"].contains(soil.name)
                || JavaBlockSupport.isOpaque(soil, dataVersion: dataVersion)
        case .smallDripleaf:
            accepts =
                soil.name == "minecraft:clay" || soil.name == "minecraft:moss_block"
                || plant.properties["waterlogged"] == "true" && SurfacePlacement.Soil.ground.accepts(soil.name)
        case .bamboo:
            accepts =
                SurfacePlacement.Soil.ground.accepts(soil.name) && soil.name != "minecraft:farmland"
                || SurfacePlacement.Soil.sand.accepts(soil.name)
                || ["minecraft:gravel", "minecraft:suspicious_gravel", "minecraft:bamboo", "minecraft:bamboo_sapling"].contains(soil.name)
        case .floorAttachment(let center):
            accepts = try JavaBlockSupport.supports(soil, face: .up, center: center, dataVersion: dataVersion)
        case .ceilingAttachment:
            accepts = try JavaBlockSupport.supports(soil, face: .down, center: plant.name != "minecraft:hanging_roots", dataVersion: dataVersion)
        case .faceAttachment(let fallback):
            accepts = try JavaBlockSupport.supports(soil, face: facing(plant, fallback: fallback), dataVersion: dataVersion)
        case .growing(let direction, let head, let body):
            guard head != "minecraft:kelp" || soil.name != "minecraft:magma_block",
                try soil.name == head || soil.name == body || JavaBlockSupport.supports(soil, face: direction, dataVersion: dataVersion)
            else { return try removed() }
            let next = point + direction.vector
            guard growthChanged(next) else { return nil }
            let neighbour = try read(next)
            let continues = neighbour.name == head || neighbour.name == body
            let name = continues ? body : head
            guard name != plant.name else { return nil }
            var properties = plant.properties
            properties["age"] = continues ? nil : "0"
            return BlockState(name: name, properties: properties)
        case .bigDripleaf(let stem):
            guard
                SurfacePlacement.Soil.ground.accepts(soil.name) || soil.name == "minecraft:clay" || soil.name == "minecraft:big_dripleaf_stem"
                    || !stem && soil.name == "minecraft:big_dripleaf"
            else {
                return try removed()
            }
            if stem {
                let above = try read(point + BlockDirection.up.vector)
                accepts = above.name == "minecraft:big_dripleaf" || above.name == "minecraft:big_dripleaf_stem"
            } else {
                accepts = true
            }
        case .cocoa:
            accepts = ["minecraft:jungle_log", "minecraft:jungle_wood", "minecraft:stripped_jungle_log", "minecraft:stripped_jungle_wood"].contains(soil.name)
        case .chorusStem:
            accepts = try ChorusSupport.stemSurvives(on: soil, at: point, read: read)
        case .chorusFlower:
            accepts = try ChorusSupport.flowerSurvives(on: soil, at: point, read: read)
        case .pointedDripstone(let direction):
            accepts = try PointedDripstone.supports(soil, facing: direction, dataVersion: dataVersion)
        case .multiface, .vine: return nil
        }
        return accepts ? nil : try removed()
    }

    private func cactusSupported(
        _ soil: BlockState, at point: BlockPosition, dataVersion: Int, read: (BlockPosition) throws -> BlockState
    ) throws -> Bool {
        guard soil.name == "minecraft:cactus" || SurfacePlacement.Soil.sand.accepts(soil.name) else { return false }
        for side in BlockDirection.horizontal {
            let neighbour = try read(point + side.vector)
            if try JavaBlockSupport.isSolid(neighbour, dataVersion: dataVersion) || FluidKind.of(neighbour) == 2 { return false }
        }
        return try !JavaBlockSupport.isLiquid(read(point + BlockDirection.up.vector), dataVersion: dataVersion)
    }

    private func caneSupported(_ soil: BlockState, at support: BlockPosition, read: (BlockPosition) throws -> BlockState) throws -> Bool {
        if soil.name == "minecraft:sugar_cane" { return true }
        guard SurfacePlacement.Soil.ground.accepts(soil.name) && soil.name != "minecraft:farmland" || SurfacePlacement.Soil.sand.accepts(soil.name) else {
            return false
        }
        var unavailable: Error?
        for side in BlockDirection.horizontal {
            do {
                let neighbour = try read(support + side.vector)
                if FluidKind.of(neighbour) == 1 || neighbour.name == "minecraft:frosted_ice" { return true }
            } catch { unavailable = error }
        }
        if let unavailable { throw unavailable }
        return false
    }

    private func attachment(
        for plant: BlockState, at point: BlockPosition, dataVersion: Int, read: (BlockPosition) throws -> BlockState
    ) throws -> BlockState? {
        var properties = plant.properties
        var above: BlockState?
        for direction in BlockDirection.faces where properties[direction.rawValue] == "true" {
            let support = try read(point + direction.vector)
            var attached = try JavaBlockSupport.canAttach(to: support, face: direction.opposite, dataVersion: dataVersion)
            if !attached, case .vine = self, direction != .up, direction != .down {
                if above == nil { above = try read(point + BlockDirection.up.vector) }
                attached = above?.name == plant.name && above?.properties[direction.rawValue] == "true"
            }
            properties[direction.rawValue] = attached ? "true" : "false"
        }
        guard BlockDirection.faces.contains(where: { properties[$0.rawValue] == "true" }) else {
            return try SurfacePlacement.waterState(.init(state: .air, retainsWater: true), replacing: plant, dataVersion: dataVersion)
        }
        let result = BlockState(name: plant.name, properties: properties)
        return result == plant ? nil : result
    }
}
