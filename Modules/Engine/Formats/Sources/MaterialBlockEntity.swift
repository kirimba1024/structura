import WorldModel

package enum MaterialBlockEntity {
    package static func validate(_ object: BlockEntity, from source: BlockState, to target: BlockState, dataVersion: Int) throws {
        let id = BlockEntityType.id(for: source)
        let point = object.position
        let root = object.data
        guard let x = Int32(exactly: point.x), let y = Int32(exactly: point.y), let z = Int32(exactly: point.z),
            ["minecraft:sign", "minecraft:hanging_sign", "minecraft:shulker_box", "minecraft:banner"].contains(id),
            BlockEntityType.id(for: target) == id, case .compound = root, root["id"] == .string(id),
            root["x"] == .int(x), root["y"] == .int(y), root["z"] == .int(z)
        else {
            throw WorldError.invalid(
                "Cannot preserve block data at \(point.x), \(point.y), \(point.z) during material replacement. Use a compatible sign, shulker box or banner")
        }
        if let version = root["DataVersion"] {
            guard case .int(let storedVersion) = version, Int(storedVersion) == dataVersion else {
                throw WorldError.invalid("Block data uses a different or unknown DataVersion; no material replacement was applied")
            }
        }
        switch id {
        case "minecraft:sign", "minecraft:hanging_sign":
            for key in ["front_text", "back_text"] {
                guard let text = root[key] else { continue }
                guard case .compound = text else { throw invalid(key) }
                for field in ["messages", "filtered_messages"] {
                    if let value = text[field] {
                        guard case .list(type: 8, let lines) = value, lines.count == 4, lines.allSatisfy({ $0.text != nil }) else {
                            throw invalid(key + "." + field)
                        }
                    }
                }
                if let color = text["color"], color.text == nil { throw invalid(key + ".color") }
                if let glowing = text["has_glowing_text"], glowing != .byte(0) && glowing != .byte(1) { throw invalid(key + ".has_glowing_text") }
            }
            if let waxed = root["is_waxed"], waxed != .byte(0) && waxed != .byte(1) { throw invalid("is_waxed") }
        case "minecraft:shulker_box":
            var slots = Set<Int>()
            for item in try root["Items"]?.compounds("shulker Items") ?? [] {
                let count = item[dataVersion >= ItemStackSchema.componentsVersion ? "count" : "Count"]
                guard case .byte(let storedSlot)? = item["Slot"], (0..<27).contains(Int(storedSlot)), slots.insert(Int(storedSlot)).inserted,
                    let identifier = item["id"]?.text, !identifier.isEmpty,
                    let count, count.tag == (dataVersion >= ItemStackSchema.componentsVersion ? 3 : 1),
                    let amount = count.integer, amount > 0
                else {
                    throw invalid("Items")
                }
                for field in ["tag", "components"] {
                    if let value = item[field] {
                        guard case .compound = value else { throw invalid("Items." + field) }
                    }
                }
            }
        case "minecraft:banner":
            let modern = dataVersion >= ItemStackSchema.componentsVersion
            let key = modern ? "patterns" : "Patterns"
            for pattern in try root[key]?.compounds("banner patterns") ?? [] {
                guard pattern[modern ? "pattern" : "Pattern"]?.text != nil else { throw invalid(key) }
                if modern {
                    guard pattern["color"]?.text != nil else { throw invalid(key + ".color") }
                } else {
                    guard case .int(let color)? = pattern["Color"], (0...15).contains(color) else { throw invalid(key + ".Color") }
                }
            }
        default: break
        }
    }

    private static func invalid(_ field: String) -> WorldError {
        .invalid("Cannot preserve unsupported or damaged block data in \(field); no material replacement was applied")
    }
}
