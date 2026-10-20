import Formats
import WorldModel
import Foundation

package enum SurfacePlacement {
    package struct Surface: Equatable,Sendable {
        package let normal: BlockDirection
        package let look: SIMD3<Double>
        package let upper: Bool
        package init(normal: BlockDirection,heading: BlockDirection = .north,upper: Bool = false,look: SIMD3<Double>? = nil) {
            self.normal = normal; self.look = look ?? SIMD3<Double>(heading.vector); self.upper = upper
        }
        package var heading: BlockDirection {
            abs(look.x) > abs(look.z) ? look.x > 0 ? .east : .west : look.z > 0 ? .south : .north
        }
        package var direction: BlockDirection {
            abs(look.y) > max(abs(look.x),abs(look.z)) ? look.y > 0 ? .up : .down : heading
        }
        package var rotation: Int {
            guard look.x.isFinite,look.z.isFinite else { return 0 }
            return Int(floor((atan2(-look.x,look.z)*180/Double.pi+180)/22.5+0.5)) & 15
        }
        package static func == (lhs: Self,rhs: Self) -> Bool {
            lhs.normal == rhs.normal && lhs.upper == rhs.upper && lhs.heading == rhs.heading && lhs.direction == rhs.direction && lhs.rotation == rhs.rotation
        }
    }

    private enum Facing: Equatable {
        case surface,intoSurface,look,awayFromLook,heading,awayFromHeading,clockwiseHeading,hopper,attached,bell
    }
    private static let facing: [String:Facing] = {
        let groups: [(Facing,[String])] = [
            (.surface,["amethyst_cluster","end_rod","lightning_rod","shulker_box","wall_torch","redstone_wall_torch","wall_sign","wall_hanging_sign","wall_banner","wall_skull","wither_wall_skull","player_wall_head","piglinwallskull","ladder","coral_wall_fan","base_coral_wall_fan","trip_wire_hook"]),
            (.intoSurface,["cocoa"]),(.look,["observer"]),
            (.awayFromLook,["piston_base","dispenser","dropper","barrel","command"]),
            (.heading,["stair","weathering_copper_stair","door","weathering_copper_door","bed","fence_gate","campfire","small_dripleaf","big_dripleaf","big_dripleaf_stem"]),
            (.awayFromHeading,["chest","trapped_chest","ender_chest","furnace","blast_furnace","smoker","beehive","loom","lectern","stonecutter","carved_pumpkin","jack_o_lantern","glazed_terracotta","chiseled_book_shelf","repeater","comparator","end_portal_frame","calibrated_sculk_sensor","decorated_pot","vault"]),
            (.clockwiseHeading,["anvil"]),(.hopper,["hopper"]),(.attached,["button","lever","grindstone"]),(.bell,["bell"])
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { rule,types in types.map { ("minecraft:"+$0,rule) } })
    }()

    package static func state(_ identifier: String,on surface: Surface? = nil) throws -> BlockState {
        let catalog = try BlockCatalog.shared.get(),explicit = try BlockState(identifier: identifier)
        var original = try catalog.state(identifier)
        if ["minecraft:leaves","minecraft:cherry_leaves","minecraft:mangrove_leaves"].contains(catalog.blocks[original.name]?.type ?? ""),
           explicit.properties["persistent"] == nil {
            var properties = original.properties
            properties["persistent"] = "true"
            original = BlockState(name: original.name,properties: properties)
        }
        guard let surface else { return original }
        guard surface.look.x.isFinite,surface.look.y.isFinite,surface.look.z.isFinite else { throw WorldError.invalid("Placement needs a valid look direction") }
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
        if facing[type] == .intoSurface,!horizontal { throw WorldError.invalid("This block attaches to a wall") }
        var values = definition.defaults
        for (key,value) in original.properties where definition.properties[key]?.contains(value) == true { values[key] = value }
        func set(_ key: String,_ value: String) {
            if explicit.properties[key] == nil,definition.properties[key]?.contains(value) == true { values[key] = value }
        }
        let direction: BlockDirection
        switch facing[type] {
        case .surface: direction = normal
        case .intoSurface: direction = normal.opposite
        case .look: direction = surface.direction
        case .awayFromLook: direction = surface.direction.opposite
        case .heading: direction = surface.heading
        case .awayFromHeading: direction = surface.heading.opposite
        case .clockwiseHeading: direction = BlockDirection(rawValue: BlockTransform(axis: .y,mirror: false).direction(surface.heading.rawValue))!
        case .hopper: direction = horizontal ? normal.opposite : .down
        case .attached: direction = horizontal ? normal : surface.heading
        case .bell: direction = horizontal ? normal.opposite : surface.heading
        case nil: direction = definition.properties["facing"]?.contains("up") == true ? normal : horizontal ? normal : surface.heading.opposite
        }
        set("facing",direction.rawValue)
        set("axis",normal == .up || normal == .down ? "y" : normal == .east || normal == .west ? "x" : "z")
        set("face",normal == .up ? "floor" : normal == .down ? "ceiling" : "wall")
        set("attachment",normal == .up ? "floor" : normal == .down ? "ceiling" : "single_wall")
        set("hanging",normal == .down ? "true" : "false")
        let top = normal == .down || horizontal && surface.upper
        set("half",top ? "top" : "bottom")
        if definition.properties["type"]?.contains("double") == true { set("type",top ? "top" : "bottom") }
        set("rotation",String(surface.rotation))
        if ["minecraft:vine","minecraft:glow_lichen","minecraft:sculk_vein","minecraft:multiface","minecraft:resin_clump"].contains(type) {
            for direction in BlockDirection.allCases { set(direction.rawValue,direction == normal.opposite ? "true" : "false") }
        }
        return BlockState(name: name,properties: values)
    }

}
