import Formats
import WorldModel

package enum SurfacePlacement {
    package struct Surface: Equatable,Sendable {
        package let normal: BlockDirection
        package let heading: BlockDirection
        package let upper: Bool
        package init(normal: BlockDirection,heading: BlockDirection = .north,upper: Bool = false) {
            self.normal = normal; self.heading = heading; self.upper = upper
        }
    }

    package static func state(_ identifier: String,on surface: Surface) throws -> BlockState {
        let catalog = try BlockCatalog.shared.get(),explicit = try BlockState(identifier: identifier)
        let original = try catalog.state(identifier),normal = surface.normal
        let horizontal = normal != .up && normal != .down
        let pairs = [("torch","wall_torch"),("redstone_torch","redstone_wall_torch"),("soul_torch","soul_wall_torch")]
        var name = original.name
        if let pair = pairs.first(where: { ["minecraft:"+$0.0,"minecraft:"+$0.1].contains(name) }) {
            guard normal != .down else { throw WorldError.invalid("Torches attach to floors and walls, not ceilings") }
            name = "minecraft:"+(horizontal ? pair.1 : pair.0)
        } else if name.hasPrefix("minecraft:") {
            for (floor,wall) in [("_hanging_sign","_wall_hanging_sign"),("_sign","_wall_sign"),("_banner","_wall_banner"),("_head","_wall_head"),("_skull","_wall_skull")] {
                let base: String
                if name.hasSuffix(wall) { base = String(name.dropLast(wall.count)) }
                else if name.hasSuffix(floor) { base = String(name.dropLast(floor.count)) }
                else { continue }
                let candidate = base+(horizontal ? wall : floor)
                if catalog.blocks[candidate] != nil { name = candidate }
                break
            }
        }
        guard let definition = catalog.blocks[name] else { return original }
        var values = definition.defaults
        for (key,value) in original.properties where definition.properties[key]?.contains(value) == true { values[key] = value }
        func set(_ key: String,_ value: String) {
            if explicit.properties[key] == nil,definition.properties[key]?.contains(value) == true { values[key] = value }
        }
        let followsHeading = name.hasPrefix("minecraft:") && ["_stairs","_fence_gate","_bed","_door"].contains(where: name.hasSuffix)
        let facing = followsHeading || !horizontal && definition.properties["face"] != nil ? surface.heading : horizontal ? normal : opposite(surface.heading)
        set("facing",definition.properties["facing"]?.contains("up") == true ? normal.rawValue : facing.rawValue)
        set("axis",normal == .up || normal == .down ? "y" : normal == .east || normal == .west ? "x" : "z")
        set("face",normal == .up ? "floor" : normal == .down ? "ceiling" : "wall")
        set("attachment",normal == .up ? "floor" : normal == .down ? "ceiling" : "single_wall")
        set("hanging",normal == .down ? "true" : "false")
        let top = normal == .down || horizontal && surface.upper
        set("half",top ? "top" : "bottom")
        if definition.properties["type"]?.contains("double") == true { set("type",top ? "top" : "bottom") }
        let rotations: [BlockDirection:String] = [.south:"0",.west:"4",.north:"8",.east:"12"]
        if let rotation = rotations[opposite(surface.heading)] { set("rotation",rotation) }
        if ["minecraft:vine","minecraft:glow_lichen","minecraft:sculk_vein","minecraft:resin_clump"].contains(name) {
            for direction in BlockDirection.allCases { set(direction.rawValue,direction == opposite(normal) ? "true" : "false") }
        }
        return BlockState(name: name,properties: values)
    }

    private static func opposite(_ direction: BlockDirection) -> BlockDirection {
        switch direction {
        case .up: .down
        case .down: .up
        case .north: .south
        case .south: .north
        case .east: .west
        case .west: .east
        }
    }
}
