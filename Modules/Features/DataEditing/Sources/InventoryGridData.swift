import Document
import WorldModel

package struct InventoryGridData: Sendable {
    package let entries: [Int: NBT]
    package let slots: [Int]
    package let capacity: Int
    package let loot: Bool
    package let paths: [Int: [NBTPath.Component]]
    package let equipmentIsSeparate: Bool
    package let owner: InventoryOwner

    package init(
        document: NBT, key: String, path: [NBTPath.Component], player: Bool, equipment: Bool, dataVersion: Int, check: () throws -> Void = {}
    ) throws {
        try check()
        let path = NBTPath(components: path)
        guard let root = path.value(in: document) else { throw WorldError.invalid("This inventory no longer exists") }
        let values = try equipment ? EntityEquipmentEditing.items(root, dataVersion: dataVersion) : InventoryEditing.items(root, key: key)
        entries = Dictionary(uniqueKeysWithValues: values.map { ($0["Slot"]!.integer!, $0) })
        slots =
            try equipment
            ? EntityEquipmentSlot.allCases.map(\.rawValue) : InventoryEditing.visibleSlots(root, key: key, player: player, dataVersion: dataVersion)
        capacity = equipment ? EntityEquipmentSlot.allCases.count : InventoryEditing.capacity(root, key: key, dataVersion: dataVersion)
        paths = Dictionary(
            uniqueKeysWithValues: values.enumerated().compactMap { offset, item -> (Int, [NBTPath.Component])? in
                let slot = item["Slot"]!.integer!
                if equipment {
                    guard let value = EntityEquipmentSlot(rawValue: slot),
                        let suffix = EntityEquipmentEditing.path(for: value, in: root, dataVersion: dataVersion)
                    else { return nil }
                    return (slot, path.components + suffix)
                }
                return (slot, path.components + [.key(key), .index(offset)])
            })
        loot = !equipment && InventoryEditing.usesLootTable(root, key: key)
        equipmentIsSeparate = root["equipment"] != nil
        owner = try InventoryOwner(root: document, path: path.components)
    }
}
