import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum EntityEquipmentEditing {
    package static func supports(_ root: NBT) -> Bool {
        root["equipment"] != nil || root["Equipment"] != nil || root["HandItems"] != nil || root["ArmorItems"] != nil || root["hand_items"] != nil
            || root["armor_items"] != nil || ["minecraft:armor_stand", "minecraft:mannequin"].contains(root["id"]?.text ?? "")
            || CreatureFamily.isCreature(root["id"]?.text ?? "")
    }

    package static func path(for slot: EntityEquipmentSlot, in root: NBT, dataVersion: Int) -> [NBTPath.Component]? {
        if root["equipment"] != nil
            || dataVersion >= 4325 && !["Equipment", "HandItems", "ArmorItems", "hand_items", "armor_items"].contains(where: { root[$0] != nil })
        {
            return [.key("equipment"), .key(slot.key)]
        }
        if root["Equipment"] != nil {
            let index: Int
            switch slot {
            case .mainhand: index = 0
            case .feet: index = 1
            case .legs: index = 2
            case .chest: index = 3
            case .head: index = 4
            case .offhand: return nil
            }
            return [.key("Equipment"), .index(index)]
        }
        let hands = slot == .mainhand || slot == .offhand
        let key =
            hands
            ? (root["hand_items"] != nil && root["HandItems"] == nil ? "hand_items" : "HandItems")
            : (root["armor_items"] != nil && root["ArmorItems"] == nil ? "armor_items" : "ArmorItems")
        let index = hands ? slot.rawValue : 5 - slot.rawValue
        return [.key(key), .index(index)]
    }

    package static func items(_ root: NBT, dataVersion: Int = 0) throws -> [NBT] {
        guard case .compound = root else { throw WorldError.invalid("Entity equipment requires a compound") }
        var result: [NBT] = []
        for slot in EntityEquipmentSlot.allCases {
            guard let components = path(for: slot, in: root, dataVersion: dataVersion), let key = components.first,
                case .key(let name) = key
            else { continue }
            if let stored = root[name] {
                if name == "equipment" {
                    guard case .compound = stored else { throw WorldError.invalid("equipment is not a compound; use typed NBT") }
                } else {
                    _ = try stored.compounds(name)
                }
            }
            guard let item = NBTPath(components: components).value(in: root) else { continue }
            guard case .compound(var fields) = item else { throw WorldError.invalid("Equipment slot is not an item compound") }
            if fields.isEmpty || item["id"]?.text == "minecraft:air" { continue }
            guard item["id"]?.text != nil else { throw WorldError.invalid("Equipment item has no supported ID; use typed NBT") }
            if let count = ItemStackSchema.countTag(in: item), count.integer == nil {
                throw WorldError.invalid("Equipment count is not an integer; use typed NBT")
            }
            fields["Slot"] = .byte(Int8(slot.rawValue))
            if ItemStackSchema.countTag(in: item) == nil { fields["count"] = .int(1) }
            result.append(.compound(fields))
        }
        return result
    }

    package static func update(
        _ root: NBT, slot: Int, item: String, count: Int, dataVersion: Int, gameVersion: Int? = nil, fromCatalog: Bool = false
    ) throws -> NBT {
        let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
        guard let slot = EntityEquipmentSlot(rawValue: slot), (0...maximum).contains(count), case .compound(var fields) = root else {
            throw WorldError.invalid("Choose an equipment slot and Quantity 0…\(maximum)")
        }
        let existing = try items(root, dataVersion: dataVersion)
        if count == 0, !existing.contains(where: { $0["Slot"]?.integer == slot.rawValue }) { return root }
        guard let path = path(for: slot, in: root, dataVersion: dataVersion), case .key(let key) = path[0] else {
            throw WorldError.invalid("This legacy entity has no offhand slot")
        }
        var stack = NBTCompound()
        if case .compound(let original)? = NBTPath(components: path).value(in: root) { stack = original }
        if count == 0 {
            stack = NBTCompound()
        } else {
            let id = try ItemStackSchema.identifier(item)
            if gameVersion != nil || fromCatalog {
                try JavaItemRegistry.validateChoice(id, previous: stack["id"]?.text, gameVersion: gameVersion ?? 0, fromCatalog: fromCatalog)
            }
            stack["id"] = .string(id)
            try ItemStackSchema(dataVersion: dataVersion).updateCount(count, in: &stack)
        }
        if key == "equipment" {
            var equipment = NBTCompound()
            if case .compound(let original)? = fields[key] { equipment = original }
            equipment[slot.key] = count == 0 ? nil : .compound(stack)
            fields[key] = .compound(equipment)
        } else {
            guard case .index(let index) = path[1] else { throw WorldError.invalid("Invalid equipment slot") }
            var values = try root[key]?.compounds(key) ?? []
            let size = key == "Equipment" ? 5 : key == "HandItems" || key == "hand_items" ? 2 : 4
            while values.count < max(size, index + 1) { values.append(.compound([:])) }
            values[index] = .compound(stack)
            fields[key] = .list(type: 10, values)
        }
        return .compound(fields)
    }
}
