import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum InventoryEditing {
    package static func containsInventory(_ root: NBT) -> Bool {
        if root["Items"] != nil || root["Inventory"] != nil { return true }
        return ContainerSchema.capacity(for: root["id"]?.text ?? "") != nil
    }

    package static func usesLootTable(_ root: NBT, key: String = "Items") -> Bool {
        key == "Items" && root["LootTable"]?.text != nil
    }

    package static func items(_ root: NBT, key: String = "Items") throws -> [NBT] {
        let items = try root[key]?.compounds(key) ?? []
        var slots = Set<Int>()
        for item in items {
            guard let slot = item["Slot"]?.integer, (-128...127).contains(slot), slots.insert(slot).inserted,
                item["id"]?.text != nil, ItemStackSchema.countTag(in: item)?.integer != nil
            else { throw WorldError.invalid("This inventory uses an unsupported slot or item schema; use typed NBT") }
        }
        return items
    }

    package static func capacity(_ root: NBT, key: String = "Items") -> Int {
        if key == "Inventory" { return 36 }
        return ContainerSchema.capacity(for: root["id"]?.text ?? "") ?? 27
    }

    package static func visibleSlots(_ root: NBT, key: String = "Items", player: Bool = false) throws -> [Int] {
        let stored = try items(root, key: key).compactMap { $0["Slot"]?.integer }
        let largest = stored.filter { $0 >= 0 && $0 < 100 }.max() ?? 0
        var slots = Array(0..<max(capacity(root, key: key), largest + 1))
        if player, key == "Inventory", root["equipment"] == nil { slots += PlayerEquipmentSlot.allCases.map(\.rawValue) }
        slots += stored.filter { !slots.contains($0) }.sorted()
        return slots
    }

    package static func update(
        _ root: NBT, slot: Int, item: String, count: Int, dataVersion: Int, key: String = "Items", gameVersion: Int? = nil, fromCatalog: Bool = false
    ) throws -> NBT {
        let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
        guard (-128...127).contains(slot), (0...maximum).contains(count), case .compound(var fields) = root else {
            throw WorldError.invalid("Slot must be −128…127; Quantity must be 0…\(maximum)")
        }
        var entries = try items(root, key: key)
        let original = entries
        let index = entries.firstIndex { $0["Slot"]?.integer == slot }
        if count == 0 {
            guard let index else { return root }
            entries.remove(at: index)
        } else {
            let name = try ItemStackSchema.identifier(item)
            if gameVersion != nil || fromCatalog {
                try JavaItemRegistry.validateChoice(
                    name, previous: index.flatMap { entries[$0]["id"]?.text }, gameVersion: gameVersion ?? 0, fromCatalog: fromCatalog)
            }
            var entry = NBTCompound()
            if let index, case .compound(let original) = entries[index] { entry = original }
            entry["Slot"] = try (entry["Slot"] ?? .byte(0)).replacingInteger(slot)
            entry["id"] = .string(name)
            try ItemStackSchema(dataVersion: dataVersion).updateCount(count, in: &entry)
            if let index { entries[index] = .compound(entry) } else { entries.append(.compound(entry)) }
        }
        if entries != original, usesLootTable(root, key: key) {
            fields["LootTable"] = nil
            fields["LootTableSeed"] = nil
        }
        fields[key] = .list(type: 10, entries.sorted { $0["Slot"]!.integer! < $1["Slot"]!.integer! })
        return .compound(fields)
    }
}
