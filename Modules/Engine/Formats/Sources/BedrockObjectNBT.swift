import WorldModel
import Foundation

package enum BedrockObjectNBT {
    package static func java(_ node: NBT,at point: BlockPosition,state: BlockState) throws -> BlockEntity {
        guard case .compound(let source) = node else { throw WorldError.invalid("Invalid Bedrock block entity") }
        guard [point.x,point.y,point.z].allSatisfy({ Int32(exactly: $0) != nil }) else {
            throw WorldError.invalid("Bedrock block entity coordinate is out of range")
        }
        var fields = source
        fields["StructuraBedrockNBT"] = node
        fields["id"] = try .string(identifier(source["id"]?.text ?? "",state: state))
        if let items = source["Items"] {
            fields["Items"] = .list(type: 10,try items.compounds("Items").map { item in
                guard case .compound(var fields) = item else { throw WorldError.invalid("Invalid Bedrock inventory item") }
                if let name = fields["Name"]?.text { fields["id"] = .string(name) }
                if let count = fields["Count"]?.integer {
                    guard let value = Int32(exactly: count) else { throw WorldError.invalid("Bedrock item count exceeds a signed integer") }
                    fields["count"] = .int(value)
                }
                return .compound(fields)
            })
        }
        if state.name.contains("sign") {
            for (from,to) in [("FrontText","front_text"),("BackText","back_text")] {
                let text = source[from]?["Text"]?.text ?? (from == "FrontText" ? source["Text"]?.text : nil) ?? ""
                let lines = Array(text.components(separatedBy: "\n").prefix(4))
                fields[to] = .compound(["messages":.list(type: 8,try (0..<4).map { i in
                    .string(String(decoding: try JSONSerialization.data(withJSONObject: ["text":i < lines.count ? lines[i] : ""],options: .sortedKeys),as: UTF8.self))
                }),"color":.string("black"),"has_glowing_text":source[from]?["IgnoreLighting"] ?? source["IgnoreLighting"] ?? .byte(0)])
            }
            fields["is_waxed"] = source["IsWaxed"] ?? .byte(0)
        }
        return BlockEntity(position: point,data: .compound(fields)).moved(to: point)
    }

    package static func bedrock(_ object: BlockEntity) throws -> NBT {
        guard case .compound(let source) = object.data else { throw WorldError.invalid("Invalid Java block entity") }
        var fields: [String: NBT]
        if case .compound(let original)? = source["StructuraBedrockNBT"] { fields = original }
        else { fields = source }
        fields["StructuraJavaNBT"] = .compound(source.filter { $0.key != "StructuraBedrockNBT" })
        fields["StructuraBedrockNBT"] = nil
        if fields["id"]?.text?.contains(":") != false {
            let id = source["id"]?.text?.split(separator: ":").last.map(String.init) ?? ""
            let aliases = ["brewing_stand":"BrewingStand","end_gateway":"EndGateway","end_portal":"EndPortal","enchanting_table":"EnchantTable","command_block":"CommandBlock","mob_spawner":"MobSpawner","shulker_box":"ShulkerBox"]
            fields["id"] = .string(aliases[id] ?? id.split(separator: "_").map { $0.prefix(1).uppercased()+$0.dropFirst() }.joined())
        }
        for key in ["CustomName","Lock","LootTable","LootTableSeed","BurnTime","CookTime"] { if let value = source[key] { fields[key] = value } }
        if let items = source["Items"] {
            fields["Items"] = .list(type: 10,try items.compounds("Items").map { item in
                guard case .compound(var fields) = item else { throw WorldError.invalid("Invalid inventory item") }
                if let name = fields.removeValue(forKey: "id")?.text { fields["Name"] = .string(name) }
                if let count = fields.removeValue(forKey: "count")?.integer {
                    guard let byte = Int8(exactly: count) else { throw WorldError.invalid("Bedrock item count exceeds a signed byte") }
                    fields["Count"] = .byte(byte)
                }
                if fields["Damage"] == nil { fields["Damage"] = .short(0) }
                return .compound(fields)
            })
        }
        for (from,to) in [("front_text","FrontText"),("back_text","BackText")] {
            if let messages = source[from]?["messages"]?.items {
                func plain(_ value: Any) -> String {
                    if let string = value as? String { return string }
                    if let list = value as? [Any] { return list.map(plain).joined() }
                    if let object = value as? [String: Any] { return (object["text"] as? String ?? "")+(object["extra"] as? [Any] ?? []).map(plain).joined() }
                    return ""
                }
                let lines = messages.map { value -> String in
                    let text = value.text ?? ""
                    return (try? JSONSerialization.jsonObject(with: Data(text.utf8),options: .fragmentsAllowed)).map(plain) ?? text
                }
                var text: [String: NBT] = [:]
                if case .compound(let original)? = fields[to] { text = original }
                text["Text"] = .string(lines.joined(separator: "\n")); text["IgnoreLighting"] = source[from]?["has_glowing_text"] ?? .byte(0)
                fields[to] = .compound(text)
            }
        }
        for (key,value) in zip(["x","y","z"],[object.position.x,object.position.y,object.position.z]) {
            guard let coordinate = Int32(exactly: value) else { throw WorldError.invalid("Bedrock block entity coordinate is out of range") }
            fields[key] = .int(coordinate)
        }
        return .compound(fields)
    }

    private static func identifier(_ id: String,state: BlockState) throws -> String {
        let aliases = ["BrewingStand":"brewing_stand","EnchantTable":"enchanting_table","EndGateway":"end_gateway","EndPortal":"end_portal","MobSpawner":"mob_spawner","ShulkerBox":"shulker_box","Music":"noteblock"]
        if state.name.hasSuffix("_hanging_sign") { return "minecraft:hanging_sign" }
        if state.name.hasSuffix("_sign") { return "minecraft:sign" }
        return try aliases[id].map { "minecraft:"+$0 } ?? LegacyObjectNBT.identifier(id)
    }
}
