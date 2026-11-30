import Assets
import Document
import Formats
import Foundation
import WorldModel

struct SelectionInstanceInformation: Sendable {
    let facts: [ResourceKnowledge.Fact]
    let resource: WikiSchema.Resource?

    static func wikiResource(_ value: NBT?, entity: Bool = false, player: Bool = false, state: BlockState? = nil) -> WikiSchema.Resource? {
        if player { return .init(resourceID: "minecraft:player", kind: .entity) }
        if entity, let type = value?["id"]?.text {
            if type == "minecraft:item", let id = (value?["Item"] ?? value?["item"])?["id"]?.text {
                return .init(resourceID: id, kind: .item)
            }
            return .init(resourceID: type, kind: .entity)
        }
        return state.map { .init(resourceID: $0.name, kind: .block) }
    }

    static func read(_ root: NBT, entities: Bool, player: Bool = false, state: BlockState? = nil, dataVersion: Int) throws -> Self {
        let roots = entities ? root["Entities"]?.items ?? [] : [root]
        if entities, roots.count != 1 {
            let all = try WorldEntity.read(.list(type: 10, roots))
            let types = Dictionary(grouping: roots, by: { $0["id"]?.text ?? "Unknown type" })
            var facts = [
                ResourceKnowledge.Fact(title: "Root entities", text: roots.count.formatted()),
                .init(title: "Passengers", text: max(0, all.count - roots.count).formatted()),
            ]
            for key in types.keys.sorted() { facts.append(.init(title: ObjectNames.display(key), text: "\(types[key]!.count) selected")) }
            for key in ["Health", "Age", "NoAI", "Invulnerable", "NoGravity", "Glowing", "Silent"] {
                let stored = roots.compactMap { $0[key] }
                guard !stored.isEmpty else { continue }
                let values = Set(stored.map { short($0) })
                let value = values.count == 1 ? values.first! : "Mixed"
                facts.append(.init(title: key, text: value + (stored.count == roots.count ? "" : " · Stored on \(stored.count) of \(roots.count)")))
            }
            return Self(facts: facts, resource: nil)
        }
        guard let value = roots.first else { return Self(facts: [.init(title: "Entities", text: "0")], resource: nil) }
        var facts: [ResourceKnowledge.Fact] = []
        let type = value["id"]?.text
        let item = value["Item"] ?? value["item"]
        let resource = wikiResource(value, entity: entities, player: player, state: state)
        if let state {
            facts.append(.init(title: "Block", text: state.name))
            for key in state.properties.keys.sorted() { facts.append(.init(title: key, text: state.properties[key]!)) }
        } else if let type {
            facts.append(.init(title: "Type", text: type))
        }
        if let position = value["Pos"] { facts.append(.init(title: "Position", text: short(position) + " blocks")) }
        if let rotation = value["Rotation"] { facts.append(.init(title: "Rotation", text: short(rotation) + " degrees")) }
        let health = ResourceKnowledge.savedHealth(value)
        if let number = health.value { facts.append(.init(title: "Health", text: String(format: "%g HP", number))) }
        if let number = health.maximum { facts.append(.init(title: "Effective maximum health", text: String(format: "%g HP", number))) }
        let fields = NBTProperties.read(value, entities: false, player: player, dataVersion: dataVersion).filter { $0.original != nil }
        var shown = Set<String>()
        for field in fields {
            guard let original = field.original, !field.path.contains(.key("Pos")), !field.path.contains(.key("Rotation")) else { continue }
            if field.path.last == .key("Health"), health.value != nil { continue }
            let title = field.group == "Item" && field.title != "Item name" ? "Item " + field.title.lowercased() : field.title
            let text: String
            if field.control == .toggle {
                text = original.number == 1 ? "On" : "Off"
            } else if field.control == .component {
                text = NBTProperties.componentText(original.text ?? "") ?? short(original)
            } else {
                text = short(original)
            }
            facts.append(.init(title: title, text: text + (field.unit.map { " " + $0 } ?? "")))
            if field.path.count == 1, case .key(let key) = field.path[0] { shown.insert(key) }
        }
        for key in [
            "CustomName", "Health", "health", "Age", "Variant", "variant", "Owner", "OwnerUUID", "Tame", "Tags", "UUID", "Dimension", "playerGameType",
            "SelectedItemSlot", "LootTable", "Lock", "BrewTime", "Fuel", "TransferCooldown",
        ] {
            guard !shown.contains(key), let stored = value[key] else { continue }
            if ["Health", "health"].contains(key), health.value != nil { continue }
            let text =
                ["Owner", "OwnerUUID", "UUID"].contains(key)
                ? EntityIdentity(.compound(["UUID": stored])).map { $0.uuid.uuidString } ?? short(stored) : short(stored)
            facts.append(.init(title: key, text: text))
        }
        if let item {
            if let id = item["id"]?.text { facts.append(.init(title: "Item", text: id)) }
            facts.append(.init(title: "Quantity", text: ItemStackSchema.countTag(in: item).map { short($0) } ?? "Not stored"))
        }
        for key in ["Inventory", "Items", "EnderItems"] {
            if let items = value[key]?.items { facts.append(.init(title: key + " entries", text: items.count.formatted())) }
        }
        for key in ["ArmorItems", "HandItems"] {
            guard let items = value[key]?.items else { continue }
            let labels = items.map { item -> String in
                guard let id = item["id"]?.text else { return item == .compound([:]) ? "Empty" : "Unrecognized slot" }
                return ObjectNames.display(id) + (ItemStackSchema.countTag(in: item).map { " ×" + short($0) } ?? "")
            }
            facts.append(.init(title: key == "ArmorItems" ? "Armor" : "Held items", text: labels.joined(separator: " · ")))
        }
        if case .compound(let equipment)? = value["equipment"] {
            for key in equipment.keys.sorted() {
                guard let item = equipment[key] else { continue }
                facts.append(.init(title: key, text: item["id"]?.text.map { ObjectNames.display($0) } ?? short(item)))
            }
        }
        if let attributes = (value["attributes"] ?? value["Attributes"])?.items {
            for attribute in attributes.prefix(24) {
                let name = (attribute["id"] ?? attribute["Name"])?.text ?? "Unrecognized attribute"
                let base = (attribute["base"] ?? attribute["Base"]).map { short($0) } ?? "Base not stored"
                let count = (attribute["modifiers"] ?? attribute["Modifiers"])?.items.count ?? 0
                facts.append(.init(title: name, text: base + (count == 0 ? "" : " · \(count) modifiers")))
            }
            if attributes.count > 24 { facts.append(.init(title: "More attributes", text: "\(attributes.count - 24) in Fields / Raw NBT")) }
        }
        if dataVersion > 0 { facts.append(.init(title: "DataVersion", text: String(dataVersion))) }
        return Self(facts: facts, resource: resource)
    }

    private static func short(_ value: NBT) -> String {
        switch value {
        case .byte, .short, .int, .long, .float, .double: return NBTOutline.editingText(value)
        case .string(let text): return String(text.prefix(512))
        case .compound(let fields): return "\(fields.count) fields · Open Fields / Raw NBT"
        case .list(_, let values) where values.count > 16: return "\(values.count) entries · Open Fields / Raw NBT"
        case .bytes(let values) where values.count > 16: return "\(values.count) bytes · Open Fields / Raw NBT"
        case .ints(let values) where values.count > 16: return "\(values.count) ints · Open Fields / Raw NBT"
        case .longs(let values) where values.count > 16: return "\(values.count) longs · Open Fields / Raw NBT"
        default: return String(((try? SNBT.encode(value)) ?? "Unrecognized stored value · Open Fields / Raw NBT").prefix(512))
        }
    }
}
