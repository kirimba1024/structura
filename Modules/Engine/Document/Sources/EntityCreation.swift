import Formats
import Foundation
import Minecraft
import Voxel
import WorldModel

package enum EntityCreationKind: String, CaseIterable, Sendable {
    case entity = "Entity"
    case item = "Dropped item"
}

package struct EntityCreation: Sendable {
    package var kind: EntityCreationKind = .entity
    package var identifier = "minecraft:cow"
    package var count = 1
    package var nbt = ""

    package func build(at position: SIMD3<Double>, dataVersion: Int) throws -> NBT {
        let name = try BlockState(identifier: identifier)
        guard name.properties.isEmpty else { throw WorldError.invalid("Use a resource ID without block properties") }
        if kind == .entity, let alternative = EntityIdentifier.translationAliases[name.name] {
            throw WorldError.invalid("\(name.name) is a translation key, not an entity ID. Use \(alternative) and edit its properties")
        }
        let template = nbt.trimmingCharacters(in: .whitespacesAndNewlines)
        let root = template.isEmpty ? NBT.compound([:]) : try SNBT.decode(template)
        guard case .compound(var fields) = root else { throw WorldError.invalid("Entity NBT must be a compound") }
        fields["id"] = .string(kind == .item ? "minecraft:item" : name.name)
        fields["Pos"] = .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)])
        if kind == .entity, CreatureFamily.isCreature(name.name), (1519...MinecraftTarget.dataVersion).contains(dataVersion),
            fields["PersistenceRequired"] == nil
        {
            fields["PersistenceRequired"] = .byte(1)
        }
        if kind == .entity, template.isEmpty {
            if let health = EntityDefaults.health(name.name, dataVersion: dataVersion) { fields["Health"] = .float(health) }
            switch name.name {
            case "minecraft:falling_block": fields["BlockState"] = .compound(["Name": .string("minecraft:sand")])
            case "minecraft:block_display": fields["block_state"] = .compound(["Name": .string("minecraft:stone")])
            case "minecraft:text_display": fields["text"] = .string("\"Text\"")
            case "minecraft:painting": fields["variant"] = .string("minecraft:kebab")
            case "minecraft:item_display", "minecraft:ominous_item_spawner":
                let item = name.name == "minecraft:item_display" ? "minecraft:apple" : "minecraft:ominous_bottle"
                let inventory = try InventoryEditing.update(.compound([:]), slot: 0, item: item, count: 1, dataVersion: dataVersion)
                if case .compound(var stack)? = inventory["Items"]?.items.first {
                    stack["Slot"] = nil
                    fields["item"] = .compound(stack)
                }
            default: break
            }
        }
        if kind == .item {
            let maximum = ItemStackSchema(dataVersion: dataVersion).maximumCount
            guard (1...maximum).contains(count) else { throw WorldError.invalid("Item count must be 1…\(maximum)") }
            let inventory = try InventoryEditing.update(.compound([:]), slot: 0, item: name.name, count: count, dataVersion: dataVersion)
            guard case .compound(var stack)? = inventory["Items"]?.items.first else { throw WorldError.invalid("Unable to create item stack") }
            if case .compound(let custom)? = fields["Item"] {
                for (key, value) in custom where !["id", "Count", "count", "Slot"].contains(key) { stack[key] = value }
            }
            stack["Slot"] = nil
            fields["Item"] = .compound(stack)
        }
        return try EntityTree.translated([.compound(fields)], by: .zero, copy: true, dataVersion: dataVersion, scope: .entity)[0]
    }
    package init(kind: EntityCreationKind = .entity, identifier: String = "minecraft:cow", count: Int = 1, nbt: String = "") {
        self.kind = kind
        self.identifier = identifier
        self.count = count
        self.nbt = nbt
    }
}
