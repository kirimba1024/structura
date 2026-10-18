import WorldModel
import Foundation

package enum LegacyObjectNBT {
    private static let names: Result<[String: String],Error> = Result {
        guard let url = Bundle.module.url(forResource: "LegacyEntityNames",withExtension: "json") else {
            throw WorldError.invalid("The legacy entity name table is missing")
        }
        let names = try JSONDecoder().decode([String: String].self,from: Data(contentsOf: url))
        guard !names.isEmpty else { throw WorldError.invalid("The legacy entity name table is empty") }
        return names
    }

    package static func identifier(_ name: String) throws -> String {
        let parts = name.split(separator: ":",maxSplits: 1)
        if parts.count == 2,parts[0] != "minecraft" { return name }
        let short = String(parts.last ?? ""),key = short.replacingOccurrences(of: "_",with: "").lowercased()
        if let known = try names.get()[key] { return known }
        let snake = short.replacingOccurrences(of: "(?<!^)(?=[A-Z])",with: "_",options: .regularExpression).replacingOccurrences(of: ".",with: "_").lowercased()
        return "minecraft:"+snake
    }

    package static func entity(_ node: NBT) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid legacy entity") }
        for key in ["Data","Extra"] {
            if case .compound(let payload)? = fields.removeValue(forKey: key) { fields.merge(payload) { _,new in new } }
        }
        guard let name = fields["id"]?.text ?? fields["Id"]?.text,!name.isEmpty else { throw WorldError.invalid("Legacy entity has no identifier") }
        let id = try identifier(name)
        fields["id"] = .string(id)
        if ["minecraft:painting","minecraft:item_frame","minecraft:glow_item_frame"].contains(id) {
            let anchor = ["TileX","TileY","TileZ"].compactMap { fields[$0]?.integer }
            if anchor.count == 3 { fields["Pos"] = .list(type: 6,anchor.map { .double(Double($0)+0.5) }) }
            if fields["Facing"] == nil,let direction = fields["Direction"]?.integer { fields["Facing"] = .byte([3,4,2,5][((direction%4)+4)%4]) }
            if let motive = fields["Motive"]?.text { fields["variant"] = try .string(identifier(motive)) }
        }
        if let most = fields["UUIDMost"],let least = fields["UUIDLeast"],case .long(let high) = most,case .long(let low) = least {
            fields["UUID"] = .ints([Int32(truncatingIfNeeded: high >> 32),Int32(truncatingIfNeeded: high),Int32(truncatingIfNeeded: low >> 32),Int32(truncatingIfNeeded: low)])
        }
        if let children = fields["Passengers"] { fields["Passengers"] = .list(type: 10,try children.compounds("Passengers").map(entity)) }
        let result = NBT.compound(fields)
        _ = try EntityTree.position(result)
        return result
    }

    package static func block(_ node: NBT,state: BlockState) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid legacy block entity") }
        let aliases = ["Trap":"dispenser","Dropper":"dropper","Cauldron":"brewing_stand","Control":"command_block","Music":"noteblock","RecordPlayer":"jukebox","EnchantTable":"enchanting_table","Airportal":"end_portal","DLDetector":"daylight_detector","MobSpawner":"mob_spawner","FlowerPot":"flower_pot"]
        if let id = fields["id"]?.text { fields["id"] = try .string(aliases[id].map { "minecraft:"+$0 } ?? identifier(id)) }
        if state.name.hasSuffix("_sign") || state.name.hasSuffix("_hanging_sign") {
            fields["id"] = .string(state.name.hasSuffix("_hanging_sign") ? "minecraft:hanging_sign" : "minecraft:sign")
            var messages: [NBT] = []
            for number in 1...4 {
                let text = fields["Text\(number)"]?.text ?? ""
                if let data = text.data(using: .utf8),(try? JSONSerialization.jsonObject(with: data,options: .fragmentsAllowed)) != nil { messages.append(.string(text)) }
                else { messages.append(.string(String(decoding: try JSONSerialization.data(withJSONObject: ["text":text],options: .sortedKeys),as: UTF8.self))) }
            }
            fields["front_text"] = .compound(["messages":.list(type: 8,messages),"color":fields["Color"] ?? .string("black"),"has_glowing_text":fields["GlowingText"] ?? .byte(0)])
        }
        return .compound(fields)
    }
}
