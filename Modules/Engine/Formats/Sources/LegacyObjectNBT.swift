import Foundation
import Minecraft
import WorldModel

package enum LegacyObjectNBT {
    private static let names: Result<[String: String], Error> = Result {
        guard let url = Bundle.module.url(forResource: "LegacyEntityNames", withExtension: "json") else {
            throw WorldError.invalid("The legacy entity name table is missing")
        }
        let names = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: url))
        guard !names.isEmpty else { throw WorldError.invalid("The legacy entity name table is empty") }
        return names
    }

    package static func identifier(_ name: String) throws -> String {
        let parts = name.split(separator: ":", maxSplits: 1)
        if parts.count == 2, parts[0] != "minecraft" { return name }
        let short = String(parts.last ?? "")
        let key = short.replacingOccurrences(of: "_", with: "").lowercased()
        if let known = try names.get()[key] { return known }
        if parts.count == 1, short.contains(".") { return name }
        let snake = short.replacingOccurrences(of: "(?<!^)(?=[A-Z])", with: "_", options: .regularExpression).replacingOccurrences(of: ".", with: "_")
            .lowercased()
        return "minecraft:" + snake
    }

    package static func entity(_ node: NBT) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid legacy entity") }
        if fields["id"] == nil && fields["Id"] == nil || fields["Pos"] == nil {
            for key in ["Data", "Extra"] {
                if case .compound(let payload)? = fields[key] { fields.merge(payload) { old, _ in old } }
            }
        }
        guard let name = fields["id"]?.text ?? fields["Id"]?.text, !name.isEmpty else { throw WorldError.invalid("Legacy entity has no identifier") }
        let id = try identifier(name)
        fields["id"] = .string(id)
        if ["minecraft:painting", "minecraft:item_frame", "minecraft:glow_item_frame"].contains(id) {
            let anchor = ["TileX", "TileY", "TileZ"].compactMap { fields[$0]?.integer }
            if fields["Pos"] == nil, anchor.count == 3 { fields["Pos"] = .list(type: 6, anchor.map { .double(Double($0) + 0.5) }) }
            if let direction = fields["Facing"]?.integer ?? fields["Direction"]?.integer ?? fields["Dir"]?.integer {
                guard (0..<6).contains(direction) else { throw WorldError.invalid("Invalid legacy hanging entity direction") }
                fields["Facing"] = .byte(direction < 4 ? [3, 4, 2, 5][direction] : Int8(direction))
            }
            if let motive = fields["Motive"]?.text { fields["variant"] = try .string(identifier(motive)) }
            if id != "minecraft:painting", anchor.count == 3 {
                let numbers = fields["Pos"]?.items.compactMap(\.number) ?? []
                if numbers.count == 3, numbers.allSatisfy({ $0.isFinite && abs($0) < WorldLimits.serializedMagnitudeExclusive }),
                    let attachment = try EntityAttachment.read(.compound(fields))
                {
                    let point = SIMD3(numbers[0], numbers[1], numbers[2])
                    let inferred = (point - 0.5 + SIMD3<Double>(attachment.direction.vector) * 0.46875).rounded(.toNearestOrAwayFromZero)
                    if (0..<3).contains(where: { abs(inferred[$0] - Double(anchor[$0])) > 2 }) {
                        for (i, key) in ["TileX", "TileY", "TileZ"].enumerated() {
                            fields[key] = try fields[key]?.replacingInteger(Int(inferred[i])) ?? .int(Int32(inferred[i]))
                        }
                    }
                }
            }
        }
        if let most = fields["UUIDMost"], let least = fields["UUIDLeast"], case .long(let high) = most, case .long(let low) = least {
            fields["UUID"] = .ints([
                Int32(truncatingIfNeeded: high >> 32), Int32(truncatingIfNeeded: high), Int32(truncatingIfNeeded: low >> 32), Int32(truncatingIfNeeded: low),
            ])
        }
        if let children = fields["Passengers"] { fields["Passengers"] = .list(type: 10, try children.compounds("Passengers").map(entity)) }
        let position = fields["Pos"]?.items.compactMap(\.number) ?? []
        guard position.count == 3, position.allSatisfy({ $0.isFinite && abs($0) < WorldLimits.serializedMagnitudeExclusive }) else {
            var record: [String: NBT] = [
                "id": .string(LegacyBlockContext.unplacedName), "Pos": .list(type: 6, [.double(0.5), .double(0.5), .double(0.5)]),
                LegacyBlockContext.unplacedField: node,
            ]
            record["UUID"] = fields["UUID"]
            return .compound(record)
        }
        let result = NBT.compound(fields)
        _ = try EntityTree.position(result)
        return result
    }

    package static func entities(_ root: NBT, size: SIMD3<Int>) throws -> [NBT] {
        let entities = try (root["Entities"]?.compounds("Entities") ?? []).map(entity)
        let bounds = BlockSelection(.zero, BlockPosition(x: size.x - 1, y: size.y - 1, z: size.z - 1))
        func contained(_ values: [NBT]) throws -> Bool {
            try values.allSatisfy { node in
                if node["id"]?.text == LegacyBlockContext.unplacedName { return true }
                return try bounds.contains(EntityTree.block(node))
            }
        }
        let origin = ["WEOriginX", "WEOriginY", "WEOriginZ"].compactMap { root[$0]?.integer }
        guard origin.count == 3, try !contained(entities) else { return entities }
        let delta = -SIMD3(Double(origin[0]), Double(origin[1]), Double(origin[2]))
        let translated = try entities.map { node in
            node["id"]?.text == LegacyBlockContext.unplacedName ? node : try EntityTree.translated([node], by: delta)[0]
        }
        return try contained(translated) ? translated : entities
    }

    private static let blockNames = [
        "Trap": "dispenser", "Dropper": "dropper", "Cauldron": "brewing_stand", "Control": "command_block", "Music": "noteblock", "RecordPlayer": "jukebox",
        "EnchantTable": "enchanting_table", "Airportal": "end_portal", "AirPortal": "end_portal", "DLDetector": "daylight_detector",
        "MobSpawner": "mob_spawner",
        "FlowerPot": "flower_pot", "Furnace": "furnace", "Chest": "chest", "EnderChest": "ender_chest", "Sign": "sign", "Skull": "skull",
        "Beacon": "beacon", "Hopper": "hopper", "Piston": "piston", "Comparator": "comparator", "Banner": "banner", "EndGateway": "end_gateway",
        "Structure": "structure_block", "ShulkerBox": "shulker_box", "Bed": "bed",
    ]
    private static let knownBlocks = Set(blockNames.keys).union(blockNames.values)

    package static func isForeignBlock(_ node: NBT) -> Bool {
        guard let id = node["id"]?.text else { return false }
        return !id.hasPrefix("minecraft:") && !knownBlocks.contains(id)
    }

    package static func block(_ node: NBT, state: BlockState) throws -> NBT {
        guard case .compound(var fields) = node else { throw WorldError.invalid("Invalid legacy block entity") }
        if let id = fields["id"]?.text, !isForeignBlock(node) {
            fields["id"] = try .string(blockNames[id].map { "minecraft:" + $0 } ?? identifier(id))
        }
        if state.name.hasSuffix("_sign") || state.name.hasSuffix("_hanging_sign") {
            fields["id"] = .string(state.name.hasSuffix("_hanging_sign") ? "minecraft:hanging_sign" : "minecraft:sign")
            var messages: [NBT] = []
            for number in 1...4 {
                let text = fields["Text\(number)"]?.text ?? ""
                if let data = text.data(using: .utf8), (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil {
                    messages.append(.string(text))
                } else {
                    messages.append(.string(String(decoding: try JSONSerialization.data(withJSONObject: ["text": text], options: .sortedKeys), as: UTF8.self)))
                }
            }
            fields["front_text"] = .compound([
                "messages": .list(type: 8, messages), "color": fields["Color"] ?? .string("black"), "has_glowing_text": fields["GlowingText"] ?? .byte(0),
            ])
        }
        return .compound(fields)
    }
}
