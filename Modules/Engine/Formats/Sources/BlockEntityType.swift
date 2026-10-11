import Minecraft
import WorldModel
import Foundation

package enum BlockEntityType {
    private static let renamed = ["spawner": "mob_spawner","moving_piston": "piston","chain_command_block": "command_block",
                                  "repeating_command_block": "command_block","soul_campfire": "campfire","bee_nest": "beehive",
                                  "suspicious_sand": "brushable_block","suspicious_gravel": "brushable_block"]

    package static func isContainer(_ state: BlockState) -> Bool { ContainerSchema.isBlock(identifier: id(for: state)) }

    package static func id(for state: BlockState) -> String {
        guard state.name.hasPrefix("minecraft:") else { return state.name }
        let name = String(state.name.dropFirst("minecraft:".count))
        let type: String
        if let known = renamed[name] { type = known }
        else if name.hasSuffix("_hanging_sign") { type = "hanging_sign" }
        else if name.hasSuffix("_sign") { type = "sign" }
        else if name.hasSuffix("_bed") { type = "bed" }
        else if name.hasSuffix("_banner") { type = "banner" }
        else if name.hasSuffix("shulker_box") { type = "shulker_box" }
        else if name.hasSuffix("_skull") || name.hasSuffix("_head") && name != "piston_head" { type = "skull" }
        else { type = name }
        return "minecraft:"+type
    }

    package static func completing(_ data: NBT,for state: BlockState) -> NBT {
        guard case .compound(var fields) = data,fields["id"]?.text?.isEmpty != false else { return data }
        fields["id"] = .string(id(for: state))
        return .compound(fields)
    }
}
