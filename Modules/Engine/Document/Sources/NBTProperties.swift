import Foundation
import Minecraft
import WorldModel

package struct NBTProperty: Identifiable, Equatable, Sendable {
    package struct Choice: Equatable, Sendable {
        package let value: String
        package let title: String
    }
    package enum Control: Equatable, Sendable {
        case number, toggle, text, component
        case choice([Choice])
    }
    package let path: [NBTPath.Component]
    package let title: String
    package let group: String
    package let control: Control
    package let original: NBT?
    package var defaultValue: NBT? = nil
    package var sharedTargets: [NBTProperty] = []
    package var mixed = false
    package var minimum: Double? = nil
    package var maximum: Double? = nil
    package var maximumExclusive = false
    package var unit: String? {
        guard control == .number else { return nil }
        if path.dropLast().last == .key("Pos") { return "blocks" }
        if group == "Enchantments" { return "levels" }
        guard case .key(let key)? = path.last else { return nil }
        switch key {
        case "Age", "BurnTime", "CookTime", "CookTimeTotal", "Delay": return "ticks"
        case "RequiredPlayerRange", "SpawnRange": return "blocks"
        case "SpawnCount", "MaxNearbyEntities": return "creatures"
        case "XpLevel", "RepairCost", "minecraft:repair_cost": return "levels"
        case "XpTotal": return "XP"
        case "Health", "AbsorptionAmount": return "HP"
        case "foodLevel", "foodSaturationLevel", "Damage", "minecraft:damage": return "points"
        default: return nil
        }
    }
    package var numericHint: String {
        guard control == .number, let value = original ?? defaultValue else { return "" }
        var lines = [NBTFieldRule.typeHint(value.tag)]
        let style = FloatingPointFormatStyle<Double>.number.grouping(.never)
        switch (minimum, maximum) {
        case (.some(let low), .some(let high)):
            lines.append("Allowed: " + low.formatted(style) + (maximumExclusive ? " ≤ value < " : "…") + high.formatted(style) + ".")
        case (.some(let low), nil): lines.append("Minimum: " + low.formatted(style) + ".")
        case (nil, .some(let high)): lines.append((maximumExclusive ? "Below: " : "Maximum: ") + high.formatted(style) + ".")
        case (nil, nil): break
        }
        if let unit { lines.append("Unit: " + unit + ".") }
        return lines.joined(separator: "\n")
    }
    package var id: String {
        if !sharedTargets.isEmpty, case .key(let key)? = path.last { return "selection." + key }
        return NBTOutline.row(.compound([:]), path: path).pathText
    }
    package var text: String {
        if mixed { return "" }
        guard let original = original ?? defaultValue else { return "" }
        if control == .toggle { return original.number == 1 ? "1" : "0" }
        if control == .component { return NBTProperties.componentText(original.text ?? "") ?? "" }
        return NBTOutline.editingText(original)
    }
}

package enum NBTProperties {
    private static let numbers: [(String, String, Double?, Double?)] = [
        ("Health", "Health", nil, nil), ("AbsorptionAmount", "Extra health", nil, nil),
        ("foodLevel", "Food", nil, nil), ("foodSaturationLevel", "Saturation", nil, nil),
        ("XpLevel", "Experience level", nil, nil), ("XpTotal", "Total experience", nil, nil),
        ("XpP", "Level progress (0–1)", nil, nil), ("Age", "Age", nil, nil),
        ("BurnTime", "Fuel time", 0, nil), ("CookTime", "Cooking progress", 0, nil),
        ("CookTimeTotal", "Cooking duration", 0, nil), ("Delay", "Spawn delay", -1, nil),
        ("SpawnCount", "Creatures per spawn", 0, nil), ("RequiredPlayerRange", "Player detection range", 0, nil),
        ("SpawnRange", "Spawn radius", 0, nil), ("MaxNearbyEntities", "Nearby creature limit", 0, nil),
        ("Damage", "Damage", 0, nil), ("minecraft:damage", "Damage", 0, nil),
        ("RepairCost", "Repair cost", 0, nil), ("minecraft:repair_cost", "Repair cost", 0, nil),
    ]
    private static let flags: [(String, String)] = [
        ("Invulnerable", "Cannot take damage"), ("Invisible", "Invisible"), ("Silent", "Silent"),
        ("NoAI", "Freeze behavior"), ("NoGravity", "Ignore gravity"), ("Glowing", "Glowing outline"),
        ("PersistenceRequired", "Prevent despawning"), ("CustomNameVisible", "Always show name"),
        ("Small", "Small size"), ("ShowArms", "Show arms"), ("NoBasePlate", "Hide base plate"),
        ("Sitting", "Sitting"), ("GlowingText", "Glowing text"), ("is_waxed", "Lock sign editing"),
    ]
    private static let dyes = [
        "White", "Orange", "Magenta", "Light blue", "Yellow", "Lime", "Pink", "Gray", "Light gray", "Cyan", "Purple", "Blue", "Brown", "Green", "Red", "Black",
    ]

    package static func read(
        _ root: NBT, entities: Bool = false, player: Bool = false, dataVersion: Int = MinecraftTarget.dataVersion, focusPath: [NBTPath.Component]? = nil
    ) -> [NBTProperty] {
        var result: [NBTProperty] = []
        func append(
            _ node: NBT, _ path: [NBTPath.Component], _ key: String, _ title: String, _ group: String, _ control: NBTProperty.Control, minimum: Double? = nil,
            maximum: Double? = nil, defaultValue: NBT? = nil
        ) {
            guard let value = node[key] ?? defaultValue else { return }
            switch control {
            case .number, .choice: guard value.number != nil else { return }
            case .toggle: guard value.number == 0 || value.number == 1 else { return }
            case .text: guard value.text != nil else { return }
            case .component: guard let text = value.text, componentText(text) != nil else { return }
            }
            var control = control
            if case .choice(var choices) = control, !choices.contains(where: { $0.value == NBTOutline.editingText(value) }) {
                choices.insert(.init(value: NBTOutline.editingText(value), title: "Other (\(NBTOutline.editingText(value)))"), at: 0)
                control = .choice(choices)
            }
            let rule = NBTFieldRule.player([.key(key)])
            result.append(
                NBTProperty(
                    path: path + [.key(key)], title: title, group: group, control: control, original: node[key], defaultValue: defaultValue,
                    minimum: minimum ?? rule?.minimum,
                    maximum: maximum ?? rule?.maximum, maximumExclusive: rule?.maximumExclusive ?? false))
        }
        func visit(_ node: NBT, path: [NBTPath.Component], group: String, depth: Int = 0) {
            guard depth < 8, result.count < 512 else { return }
            for (key, title, minimum, maximum) in numbers { append(node, path, key, title, group, .number, minimum: minimum, maximum: maximum) }
            let entityID = node["id"]?.text ?? ""
            let creature = CreatureFamily.isCreature(entityID)
            let armorStand = entityID == "minecraft:armor_stand"
            let knownEntity =
                depth == 0 && !player && (entities || node["Pos"]?.items.count == 3) && (creature || armorStand)
                && (1519...MinecraftTarget.dataVersion).contains(dataVersion)
            for key in ["CustomName", "Name", "minecraft:custom_name", "minecraft:item_name"] {
                append(
                    node, path, key, key == "minecraft:item_name" ? "Item name" : key == "Name" ? "Name" : "Custom name", group,
                    dataVersion >= 1519 ? .component : .text)
            }
            if depth == 0, !player, dataVersion <= MinecraftTarget.dataVersion, node["CustomName"] == nil, node["id"]?.text?.hasPrefix("minecraft:") == true,
                (entities || node["Pos"]?.items.count == 3) && node["Item"] == nil && node["item"] == nil || InventoryEditing.containsInventory(node)
            {
                result.append(
                    NBTProperty(
                        path: path + [.key("CustomName")], title: "Custom name", group: group, control: dataVersion >= 1519 ? .component : .text, original: nil)
                )
            }
            if node["id"]?.text != nil, (node["Count"]?.integer ?? node["count"]?.integer) != nil, dataVersion <= MinecraftTarget.dataVersion {
                let suffix: [NBTPath.Component] =
                    dataVersion >= 3837 ? [.key("components"), .key("minecraft:custom_name")] : [.key("tag"), .key("display"), .key("Name")]
                if NBTPath(components: suffix).value(in: node) == nil {
                    result.append(
                        NBTProperty(path: path + suffix, title: "Custom name", group: "Item", control: dataVersion >= 1519 ? .component : .text, original: nil))
                }
            }
            for (key, title) in flags {
                let defaults =
                    knownEntity
                    && (["Invulnerable", "Silent", "NoGravity", "Glowing", "CustomNameVisible"].contains(key)
                        || creature && ["NoAI", "PersistenceRequired"].contains(key)
                        || armorStand && ["Invisible", "Small", "ShowArms", "NoBasePlate"].contains(key))
                append(node, path, key, title, group, .toggle, defaultValue: defaults ? .byte(0) : nil)
            }
            for key in ["Lock", "LootTable", "DeathLootTable", "title", "author"] {
                let titles = [
                    "Lock": "Required key name", "LootTable": "Loot table", "DeathLootTable": "Drops loot table", "title": "Title", "author": "Author",
                ]
                append(node, path, key, titles[key]!, group, .text)
            }
            if player, depth == 0 {
                let modes = NBTFieldRule.player([.key("playerGameType")])!.choices.map { NBTProperty.Choice(value: $0.value, title: $0.label) }
                append(node, path, "playerGameType", "Game mode", group, .choice(modes))
                append(node, path, "SelectedItemSlot", "Selected hotbar slot", group, .number)
            }
            if entityID == "minecraft:area_effect_cloud", node["Color"] != nil {
                append(node, path, "Color", "Effect color (RGB)", group, .number, minimum: 0, maximum: 16_777_215)
            }
            let dyeKeys =
                entityID == "minecraft:sheep" || entityID == "minecraft:shulker"
                ? ["Color"]
                : entityID == "minecraft:wolf" || entityID == "minecraft:cat" ? ["CollarColor"] : []
            for key in dyeKeys where node[key] != nil {
                let choices = dyes.enumerated().map { NBTProperty.Choice(value: String($0.offset), title: $0.element) }
                append(node, path, key, key == "Color" ? "Wool / shell color" : "Collar color", group, .choice(choices))
            }
            if let positions = node["Pos"]?.items, positions.count == 3 {
                for (axis, value) in positions.enumerated() where value.number != nil {
                    let rule = NBTFieldRule.player([.key("Pos"), .index(axis)])!
                    result.append(
                        NBTProperty(
                            path: path + [.key("Pos"), .index(axis)], title: "Position " + ["X", "Y", "Z"][axis], group: group, control: .number,
                            original: value,
                            minimum: rule.minimum, maximum: rule.maximum, maximumExclusive: rule.maximumExclusive))
                }
            }
            for key in ["Enchantments", "StoredEnchantments", "ench"] {
                for (index, enchantment) in (node[key]?.items ?? []).prefix(128).enumerated() {
                    guard let level = enchantment["lvl"], level.number != nil else { continue }
                    let name = enchantment["id"]?.text.map { $0.hasPrefix("minecraft:") ? ObjectNames.display($0) : $0 } ?? "Enchantment \(index+1)"
                    result.append(
                        NBTProperty(
                            path: path + [.key(key), .index(index), .key("lvl")], title: name, group: "Enchantments", control: .number, original: level,
                            minimum: 0))
                }
            }
            for key in ["minecraft:enchantments", "minecraft:stored_enchantments"] {
                if case .compound(let levels)? = node[key]?["levels"] {
                    for name in levels.keys.sorted().prefix(128) where levels[name]?.number != nil {
                        result.append(
                            NBTProperty(
                                path: path + [.key(key), .key("levels"), .key(name)], title: name.hasPrefix("minecraft:") ? ObjectNames.display(name) : name,
                                group: "Enchantments", control: .number, original: levels[name], minimum: 0))
                    }
                }
            }
            for key in ["Text1", "Text2", "Text3", "Text4"] { append(node, path, key, "Line " + String(key.suffix(1)), "Sign text", .component) }
            for key in ["front_text", "back_text"] {
                for (index, value) in (node[key]?["messages"]?.items ?? []).prefix(4).enumerated() where value.text.flatMap(componentText) != nil {
                    result.append(
                        NBTProperty(
                            path: path + [.key(key), .key("messages"), .index(index)], title: "Line \(index+1)",
                            group: key == "front_text" ? "Front text" : "Back text", control: .component, original: value))
                }
            }
            for key in ["Item", "item", "tag", "components", "display"] {
                if let child = node[key] { visit(child, path: path + [.key(key)], group: key == "Item" || key == "item" ? "Item" : group, depth: depth + 1) }
            }
        }
        if let focusPath {
            if let node = NBTPath(components: focusPath).value(in: root) { visit(node, path: focusPath, group: "Item") }
        } else if entities {
            let nodes = root["Entities"]?.items ?? []
            for (index, node) in nodes.prefix(64).enumerated() {
                let id = node["id"]?.text ?? "Object"
                let name = id.hasPrefix("minecraft:") ? ObjectNames.display(id) : id
                visit(node, path: [.key("Entities"), .index(index)], group: name + (nodes.count > 1 ? " · \(index+1)" : ""))
            }
        } else {
            visit(root, path: [], group: player ? "Player" : "Properties")
        }
        return result
    }

    package static func sharedEntityFlags(_ root: NBT, dataVersion: Int) throws -> [NBTProperty] {
        guard let list = root["Entities"] else { throw WorldError.invalid("The selected entity set is unavailable") }
        let nodes = try list.compounds("Selected entities")
        guard nodes.count <= 4096 else { throw WorldError.invalid("The selected entity set is too large for shared property actions") }
        guard !nodes.isEmpty else { return [] }
        let supported = ["Invulnerable", "NoAI", "NoGravity", "Glowing", "Silent", "PersistenceRequired", "CustomNameVisible"]
        let values = nodes.indices.map { index in
            read(root, entities: true, dataVersion: dataVersion, focusPath: [.key("Entities"), .index(index)]).filter {
                $0.control == .toggle && $0.path.count == 3
            }
        }
        return supported.compactMap { key in
            let targets = values.compactMap { fields in fields.first { $0.path.last == .key(key) } }
            guard targets.count == nodes.count, let first = targets.first else { return nil }
            let mixed = Set(targets.map(\.text)).count > 1
            var property = NBTProperty(
                path: first.path, title: first.title, group: "Selected entities",
                control: .choice(
                    (mixed ? [.init(value: "", title: "Mixed · Keep unchanged")] : []) + [.init(value: "1", title: "On"), .init(value: "0", title: "Off")]),
                original: mixed ? nil : first.original, defaultValue: mixed ? nil : first.defaultValue)
            property.sharedTargets = targets
            property.mixed = mixed
            return property
        }
    }

    package static func replacing(_ root: NBT, property: NBTProperty, text: String) throws -> NBT {
        if !property.sharedTargets.isEmpty {
            guard !text.isEmpty else { return root }
            guard ["0", "1"].contains(text) else { throw WorldError.invalid("Choose on, off or keep unchanged for the selected entities") }
            return try property.sharedTargets.reduce(root) { try replacing($0, property: $1, text: text) }
        }
        let path = NBTPath(components: property.path)
        guard path.value(in: root) == property.original else {
            throw WorldError.invalid("\(property.title) changed elsewhere. Review the current value before trying again.")
        }
        let value: NBT
        if property.control == .component {
            value = .string(try component(text, replacing: property.original?.text))
        } else {
            do { value = try NBTOutline.value(text, like: property.original ?? property.defaultValue ?? .string("")) } catch {
                throw WorldError.invalid("Enter a valid value for \(property.title)")
            }
        }
        if let number = value.number {
            if property.control == .toggle, number != 0, number != 1 { throw WorldError.invalid("Choose on or off for \(property.title)") }
            guard property.minimum.map({ number >= $0 }) ?? true, property.maximum.map({ property.maximumExclusive ? number < $0 : number <= $0 }) ?? true
            else {
                throw WorldError.invalid("\(property.title) is outside the allowed range")
            }
            if case .choice(let choices) = property.control, !choices.contains(where: { Double($0.value) == number }) {
                throw WorldError.invalid("Choose a listed value for \(property.title)")
            }
        }
        if property.original != nil { return try path.replacing(in: root, with: value) }
        if value == property.defaultValue { return root }
        return try inserting(value, path: property.path, in: root)
    }

    private static func inserting(_ value: NBT, path: [NBTPath.Component], in root: NBT) throws -> NBT {
        guard let first = path.first else { return value }
        switch (first, root) {
        case (.key(let key), .compound(var fields)):
            fields[key] = try inserting(value, path: Array(path.dropFirst()), in: fields[key] ?? .compound([:]))
            return .compound(fields)
        case (.index(let index), .list(let type, var values)) where values.indices.contains(index):
            values[index] = try inserting(value, path: Array(path.dropFirst()), in: values[index])
            return .list(type: type, values)
        default: throw WorldError.invalid("The property is stored in an unfamiliar format. Open Advanced to review it.")
        }
    }

    package static func componentText(_ text: String) -> String? {
        guard let data = text.data(using: .utf8), let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return (value as? String) ?? (value as? [String: Any])?["text"] as? String
    }

    private static func component(_ text: String, replacing original: String?) throws -> String {
        var value: Any = ["text": text]
        if let original, let data = original.data(using: .utf8), let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            if var fields = object as? [String: Any] {
                fields["text"] = text
                value = fields
            } else if object is String {
                value = text
            } else {
                throw WorldError.invalid("Use Advanced to edit this text component")
            }
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed, .sortedKeys]), as: UTF8.self)
    }
}
