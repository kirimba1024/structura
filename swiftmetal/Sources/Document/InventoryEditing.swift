import Foundation

enum InventoryEditing {
    static func containsInventory(_ root: NBT) -> Bool {
        if root["Items"] != nil || root["Inventory"] != nil { return true }
        return Set(["minecraft:chest","minecraft:trapped_chest","minecraft:barrel","minecraft:shulker_box","minecraft:hopper","minecraft:furnace","minecraft:blast_furnace","minecraft:smoker","minecraft:dispenser","minecraft:dropper","minecraft:brewing_stand","minecraft:chest_minecart","minecraft:hopper_minecart"]).contains(root["id"]?.text ?? "")
    }
    static func items(_ root: NBT,key: String = "Items") throws -> [NBT] {
        let items = try root[key]?.compounds(key) ?? []
        var slots = Set<Int>()
        for item in items {
            guard let slot = item["Slot"]?.integer,(-128...127).contains(slot),slots.insert(slot).inserted,
                  item["id"]?.text != nil,(item["count"] ?? item["Count"])?.integer != nil else { throw WorldError.invalid("This inventory uses an unsupported slot or item schema; use typed NBT") }
        }
        return items
    }

    static func capacity(_ root: NBT,key: String = "Items") -> Int {
        if key == "Inventory" { return 36 }
        switch root["id"]?.text {
        case "minecraft:hopper": return 5
        case "minecraft:furnace","minecraft:blast_furnace","minecraft:smoker": return 3
        case "minecraft:dispenser","minecraft:dropper": return 9
        case "minecraft:brewing_stand": return 5
        default: return 27
        }
    }

    static func visibleSlots(_ root: NBT,key: String = "Items",player: Bool = false) throws -> [Int] {
        let stored = try items(root,key: key).compactMap { $0["Slot"]?.integer }
        let largest = stored.filter { $0 >= 0 && $0 < 100 }.max() ?? 0
        var slots = Array(0..<max(capacity(root,key: key),largest+1))
        if player,key == "Inventory",root["equipment"] == nil { slots += PlayerEquipmentSlot.allCases.map(\.rawValue) }
        slots += stored.filter { !slots.contains($0) }.sorted()
        return slots
    }

    static func update(_ root: NBT,slot: Int,item: String,count: Int,dataVersion: Int,key: String = "Items") throws -> NBT {
        guard (-128...127).contains(slot),(0...127).contains(count),case .compound(var fields) = root else { throw WorldError.invalid("Slot must be −128…127; count must be 0…127") }
        let name = try BlockState(identifier: item)
        guard name.properties.isEmpty else { throw WorldError.invalid("Use an item id without block properties") }
        var entries = try items(root,key: key)
        let index = entries.firstIndex { $0["Slot"]?.integer == slot }
        if count == 0 { if let index { entries.remove(at: index) } }
        else {
            var entry: [String: NBT] = [:]
            if let index,case .compound(let original) = entries[index] { entry = original }
            entry["Slot"] = try (entry["Slot"] ?? .byte(0)).replacingInteger(slot)
            entry["id"] = .string(name.name)
            let key = entry["count"] != nil ? "count" : entry["Count"] != nil ? "Count" : dataVersion >= 3837 ? "count" : "Count"
            entry[key] = try (entry[key] ?? (key == "count" ? .int(0) : .byte(0))).replacingInteger(count)
            if let index { entries[index] = .compound(entry) } else { entries.append(.compound(entry)) }
        }
        fields[key] = .list(type: 10,entries.sorted { $0["Slot"]!.integer! < $1["Slot"]!.integer! })
        return .compound(fields)
    }
}
