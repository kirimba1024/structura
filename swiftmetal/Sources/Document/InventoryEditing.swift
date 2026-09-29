import Foundation

enum InventoryEditing {
    static func items(_ root: NBT) throws -> [NBT] {
        let items = try root["Items"]?.compounds("Items") ?? []
        var slots = Set<Int>()
        for item in items {
            guard let slot = item["Slot"]?.integer,(0...127).contains(slot),slots.insert(slot).inserted,
                  item["id"]?.text != nil,(item["count"] ?? item["Count"])?.integer != nil else { throw WorldError.invalid("This inventory uses an unsupported slot or item schema; use typed NBT") }
        }
        return items
    }

    static func update(_ root: NBT,slot: Int,item: String,count: Int,dataVersion: Int) throws -> NBT {
        guard (0...127).contains(slot),(0...127).contains(count),case .compound(var fields) = root else { throw WorldError.invalid("Slot and count must be 0…127") }
        let name = try BlockState(identifier: item)
        guard name.properties.isEmpty else { throw WorldError.invalid("Use an item id without block properties") }
        var entries = try items(root)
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
        fields["Items"] = .list(type: 10,entries.sorted { $0["Slot"]!.integer! < $1["Slot"]!.integer! })
        return .compound(fields)
    }
}
