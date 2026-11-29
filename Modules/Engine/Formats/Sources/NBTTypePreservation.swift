import Minecraft
import WorldModel

package enum NBTTypePreservation {
    package static func restore(_ input: NBT, from original: NBT, entityRoot: Bool = false) throws -> NBT {
        var current: (NBT, NBT?, NBTTypeContext)? = (input, original, entityRoot ? .entity() : .ordered)
        var value: NBT?
        var stack: [NBTTypeFrame] = []
        while true {
            if let (node, original, kind) = current {
                if let original, let frame = try NBTTypeFrame(node, original: original, kind: kind) {
                    if let next = frame.next() {
                        stack.append(frame)
                        current = next
                        continue
                    }
                    value = frame.result()
                } else {
                    value = node
                }
                current = nil
            }
            guard let result = value else { return input }
            guard let frame = stack.last else { return result }
            frame.accept(result)
            if let next = frame.next() {
                current = next
                value = nil
            } else {
                stack.removeLast()
                value = frame.result()
            }
        }
    }
}

private enum NBTTypeContext: Equatable {
    case ordered, customData
    case inventory(slotKey: String)
    case listEntries(field: String, identity: NBTListIdentity?)
    case listField(key: String, path: String, identity: NBTListIdentity?)
    case entities, itemComponents
    case entity(path: String = "")
    case entityContainer(path: String, key: String)
    case beeOccupants(field: String, entityKey: String)
    case spawnPotential(path: String)
    case entityAttribute(String, legacy: Bool)
    case consumeEffect(String)
    case writtenBook(String)
    case writtenPages(String)
    case text(String, filterable: Bool = false)
    case textHover(String)
    case legacyItemTag(String)
    case legacyHiveBlockEntityTag, legacyBannerBlockEntityTag, legacySpawnerBlockEntityTag
    case legacyProfile([NBTPath.Component])
    case legacyProfileProperties([NBTPath.Component])
    case trialSpawnerConfig(String)

    var legacyItemID: String? {
        guard case .legacyItemTag(let id) = self else { return nil }
        return id
    }
}

private enum NBTListIdentity: Equatable {
    case item, resourceID, foodEffect, consumeEffect, attributeModifier, legacyAttributeModifier, profileProperty
    case spawnPotential, spawnLootTable, merchantOffer
    case entityAttribute, legacyEntityAttribute, legacyEntityModifier

    struct Key: Hashable {
        let id: NBT
        let attribute: NBTString?
    }

    func key(for value: NBT) -> Key? {
        switch self {
        case .item:
            guard let id = value["id"]?.text else { return nil }
            return Key(id: .string(id), attribute: nil)
        case .resourceID, .foodEffect, .entityAttribute:
            let entry = self == .foodEffect ? value["effect"] : value
            guard let id = entry?["id"]?.text else { return nil }
            return Key(id: .string(ResourceIdentifier(id).identifier), attribute: nil)
        case .legacyEntityAttribute:
            guard let name = value["Name"]?.text else { return nil }
            return Key(id: .string(ResourceIdentifier(name).identifier), attribute: nil)
        case .legacyEntityModifier:
            guard case .ints(let uuid)? = value["UUID"], uuid.count == 4 else { return nil }
            return Key(id: .ints(uuid), attribute: nil)
        case .consumeEffect:
            guard let type = value["type"]?.text else { return nil }
            return Key(id: .string(ResourceIdentifier(type).identifier), attribute: nil)
        case .spawnPotential, .spawnLootTable:
            let data = value["data"]
            let name = self == .spawnPotential ? data?["entity"]?["id"] : data
            guard let id = name?.text else { return nil }
            return Key(id: .string(ResourceIdentifier(id).identifier), attribute: nil)
        case .merchantOffer:
            guard let buy = value["buy"]?["id"]?.text, let sell = value["sell"]?["id"]?.text else { return nil }
            var ids: [NBT] = [.string(ResourceIdentifier(buy).identifier), .string(ResourceIdentifier(sell).identifier)]
            if let second = value["buyB"] {
                guard let id = second["id"]?.text else { return nil }
                let identifier = ResourceIdentifier(id).identifier
                if identifier != "minecraft:air" { ids.append(.string(identifier)) }
            }
            return Key(id: .list(type: 8, ids), attribute: nil)
        case .attributeModifier:
            guard let attribute = value["type"]?.text else { return nil }
            let id: NBT
            if let identifier = value["id"]?.text {
                id = .string(identifier)
            } else if case .ints(let uuid)? = value["uuid"], uuid.count == 4 {
                id = .ints(uuid)
            } else {
                return nil
            }
            return Key(id: id, attribute: NBTString(attribute))
        case .legacyAttributeModifier:
            guard let attribute = value["AttributeName"]?.text, case .ints(let uuid)? = value["UUID"], uuid.count == 4 else { return nil }
            return Key(id: .ints(uuid), attribute: NBTString(ResourceIdentifier(attribute).identifier))
        case .profileProperty:
            guard let name = value["name"]?.text else { return nil }
            return Key(id: .string(name), attribute: nil)
        }
    }
}

private final class NBTTypeFrame {
    private var cursor: NBTChildCursor
    private let context: NBTTypeContext
    private let compound: Bool
    private let previousFields: NBTCompound
    private let previousItems: [NBT]
    private let slots: (key: String, entries: [Int: NBT])?
    private let matchedEntries: [NBT?]?
    private let tag: UInt8
    private var name: String?
    private var fields = NBTCompound()
    private var items: [NBT] = []

    init?(_ value: NBT, original: NBT, kind: NBTTypeContext) throws {
        cursor = NBTChildCursor(value, depth: 0)
        context = kind
        switch (value, original) {
        case (.compound, .compound(let old)):
            compound = true
            previousFields = old
            previousItems = []
            slots = nil
            matchedEntries = nil
            tag = 0
        case (.list(let type, let values), .list(let oldType, let old)):
            compound = false
            previousFields = NBTCompound()
            previousItems = old
            tag = values.first?.tag ?? oldType
            if case .inventory(let slotKey) = kind, oldType == 10, type == 10 || values.isEmpty {
                let keys = values.compactMap { $0[slotKey]?.integer }
                let oldKeys = old.compactMap { $0[slotKey]?.integer }
                if keys.count == values.count, oldKeys.count == old.count, Set(keys).count == keys.count, Set(oldKeys).count == oldKeys.count {
                    slots = (slotKey, Dictionary(uniqueKeysWithValues: zip(oldKeys, old)))
                } else {
                    slots = nil
                    if Self.hasInventoryTypeRisk(values, old: old), try NBTString(SNBT.encode(value)) != NBTString(SNBT.encode(original)) {
                        throw WorldError.invalid(
                            "Cannot preserve empty NBT list types after ambiguous inventory changes. Keep unique \(slotKey) values or review the typed fields before applying."
                        )
                    }
                }
            } else {
                slots = nil
            }
            if type == oldType && (type == 9 || type == 10) {
                switch kind {
                case .entities where type == 10:
                    matchedEntries = try Self.matchEntities(values, old: old)
                case .listEntries(let field, let identity) where type == 10:
                    matchedEntries = try Self.matchListEntries(values, old: old, field: field, identity: identity)
                case .beeOccupants(let field, _) where type == 10:
                    matchedEntries = try Self.matchListEntries(values, old: old, field: field, identity: nil)
                case .text(let path, _), .writtenPages(let path):
                    matchedEntries = try Self.matchListEntries(values, old: old, field: path, identity: nil)
                default: matchedEntries = nil
                }
            } else {
                matchedEntries = nil
            }
            items.reserveCapacity(values.count)
        default: return nil
        }
    }

    func next() -> (NBT, NBT?, NBTTypeContext)? {
        let index = cursor.index
        guard let (name, value) = cursor.next() else { return nil }
        self.name = name
        if let name {
            if let ownedContext = ownedChildContext(for: name, tag: value.tag) {
                return (value, previousFields[name], ownedContext)
            }
            let childContext: NBTTypeContext
            switch name {
            case _ where context == .customData: childContext = .customData
            case "Items", "Inventory", "EnderItems": childContext = .inventory(slotKey: "Slot")
            case "Entities", "Passengers": childContext = .entities
            case "components" where previousFields["id"]?.text != nil: childContext = .itemComponents
            case "Bees", "bees":
                let hive = previousFields["id"]?.text?.minecraftPath == "beehive" || (name == "Bees" && context == .legacyHiveBlockEntityTag)
                childContext = hive ? .beeOccupants(field: name, entityKey: name == "Bees" ? "EntityData" : "entity_data") : .ordered
            case "Patterns" where context == .legacyBannerBlockEntityTag:
                childContext = .listEntries(field: "tag.BlockEntityTag.Patterns", identity: nil)
            case "Patterns", "patterns":
                let banner = previousFields["id"]?.text?.minecraftPath == "banner"
                childContext = banner ? .listEntries(field: name, identity: nil) : .ordered
            case "profile" where previousFields["id"]?.text?.minecraftPath == "skull":
                childContext = .listField(key: "properties", path: "profile.properties", identity: .profileProperty)
            case "SkullOwner" where context.legacyItemID?.minecraftPath == "player_head":
                childContext = .legacyProfile([.key("tag"), .key(name)])
            case "SkullOwner" where previousFields["id"]?.text?.minecraftPath == "skull":
                childContext = .legacyProfile([.key(name)])
            case "Offers" where ["villager", "wandering_trader", "zombie_villager"].contains(previousFields["id"]?.text?.minecraftPath ?? ""):
                childContext = .listField(key: "Recipes", path: "Offers.Recipes", identity: .merchantOffer)
            case "SpawnData" where previousFields["id"]?.text?.minecraftPath == "mob_spawner",
                "spawn_data" where previousFields["id"]?.text?.minecraftPath == "trial_spawner":
                childContext = .entityContainer(path: name, key: "entity")
            case "SpawnPotentials" where previousFields["id"]?.text?.minecraftPath == "mob_spawner":
                childContext = .listEntries(field: name, identity: .spawnPotential)
            case "normal_config", "ominous_config":
                childContext = previousFields["id"]?.text?.minecraftPath == "trial_spawner" ? .trialSpawnerConfig(name) : .ordered
            case "spawn_potentials", "loot_tables_to_eject":
                let hasConfig = previousFields["normal_config"] != nil || previousFields["ominous_config"] != nil
                childContext =
                    !hasConfig && previousFields["id"]?.text?.minecraftPath == "trial_spawner"
                    ? Self.trialSpawnerListContext(for: name, prefix: "") ?? .ordered : .ordered
            case "tag" where previousFields["Count"]?.integer != nil && previousFields["count"] == nil:
                childContext = (previousFields["id"]?.text).map(NBTTypeContext.legacyItemTag) ?? .ordered
            case "AttributeModifiers" where context.legacyItemID != nil:
                childContext = .listEntries(field: "tag.AttributeModifiers", identity: .legacyAttributeModifier)
            case "Enchantments" where context.legacyItemID != nil:
                childContext = .listEntries(field: "tag.Enchantments", identity: .resourceID)
            case "StoredEnchantments" where context.legacyItemID?.minecraftPath == "enchanted_book":
                childContext = .listEntries(field: "tag.StoredEnchantments", identity: .resourceID)
            case "ChargedProjectiles" where context == .legacyItemTag("minecraft:crossbow"):
                childContext = .listEntries(field: "tag.ChargedProjectiles", identity: .item)
            case "custom_potion_effects"
            where ["potion", "splash_potion", "lingering_potion", "tipped_arrow"].contains(context.legacyItemID?.minecraftPath ?? ""):
                childContext = .listEntries(field: "tag.custom_potion_effects", identity: .resourceID)
            case "effects" where context.legacyItemID?.minecraftPath == "suspicious_stew":
                childContext = .listEntries(field: "tag.effects", identity: .resourceID)
            case "Fireworks" where context.legacyItemID?.minecraftPath == "firework_rocket":
                childContext = .listField(key: "Explosions", path: "tag.Fireworks.Explosions", identity: nil)
            case "BlockEntityTag" where ["beehive", "bee_nest"].contains(context.legacyItemID?.minecraftPath ?? ""):
                childContext = previousFields[name]?["id"] == nil ? .legacyHiveBlockEntityTag : .ordered
            case "BlockEntityTag" where context.legacyItemID.map(Self.isLegacyBannerItem) == true:
                let id = previousFields[name]?["id"]
                childContext = id == nil || id?.text?.minecraftPath == "banner" ? .legacyBannerBlockEntityTag : .ordered
            case "BlockEntityTag" where context.legacyItemID?.minecraftPath == "spawner" && previousFields[name]?["id"] == nil:
                childContext = .legacySpawnerBlockEntityTag
            default: childContext = .ordered
            }
            return (value, previousFields[name], childContext)
        }
        if let slots { return (value, value[slots.key]?.integer.flatMap { slots.entries[$0] }, .ordered) }
        let childContext: NBTTypeContext
        switch context {
        case .entities: childContext = .entity()
        case .beeOccupants(let field, let key): childContext = .entityContainer(path: "\(field)[\(index)]", key: key)
        case .listEntries(let path, .spawnPotential?): childContext = .spawnPotential(path: "\(path)[\(index)]")
        case .listEntries(let path, .entityAttribute?): childContext = .entityAttribute("\(path)[\(index)]", legacy: false)
        case .listEntries(let path, .legacyEntityAttribute?): childContext = .entityAttribute("\(path)[\(index)]", legacy: true)
        case .listEntries(let path, .consumeEffect?): childContext = .consumeEffect("\(path)[\(index)]")
        case .text(let path, _): childContext = .text("\(path)[\(index)]")
        case .writtenPages(let path): childContext = .text("\(path)[\(index)]", filterable: true)
        case .customData: childContext = .customData
        default: childContext = .ordered
        }
        if let matchedEntries { return (value, matchedEntries[index], childContext) }
        return (value, index < previousItems.count ? previousItems[index] : nil, childContext)
    }

    private func ownedChildContext(for name: String, tag: UInt8) -> NBTTypeContext? {
        switch context {
        case .listField(let key, let path, let identity) where name == key:
            return .listEntries(field: path, identity: identity)
        case .itemComponents:
            return Self.itemComponentContext(for: name, tag: tag)
        case .legacyItemTag(let id) where name == "EntityTag":
            let item = ResourceIdentifier(id)
            return item.namespace == "minecraft" && item.path.hasSuffix("_spawn_egg") ? .entity() : nil
        case .legacySpawnerBlockEntityTag:
            switch name {
            case "SpawnData": return .entityContainer(path: "tag.BlockEntityTag.SpawnData", key: "entity")
            case "SpawnPotentials": return .listEntries(field: "tag.BlockEntityTag.SpawnPotentials", identity: .spawnPotential)
            default: return nil
            }
        case .spawnPotential(let path) where name == "data":
            return .entityContainer(path: path + ".data", key: "entity")
        case .entityContainer(let path, let key) where name == key:
            return .entity(path: path + "." + name)
        case .entity(let path):
            let identity: NBTListIdentity
            switch name {
            case "active_effects": identity = .resourceID
            case "attributes": identity = .entityAttribute
            case "Attributes": identity = .legacyEntityAttribute
            default: return nil
            }
            return .listEntries(field: path.isEmpty ? name : path + "." + name, identity: identity)
        case .entityAttribute(let path, let legacy) where name == (legacy ? "Modifiers" : "modifiers"):
            return .listEntries(field: path + "." + name, identity: legacy ? .legacyEntityModifier : .resourceID)
        case .consumeEffect(let path) where name == "effects" && previousFields["type"]?.text?.minecraftPath == "apply_effects":
            return .listEntries(field: path + ".effects", identity: .resourceID)
        case .legacyProfile(let path) where name == "Properties":
            return .legacyProfileProperties(path + [.key(name)])
        case .legacyProfileProperties(let path):
            return .listEntries(field: NBTPath(components: path + [.key(name)]).text, identity: nil)
        case .trialSpawnerConfig(let path):
            return Self.trialSpawnerListContext(for: name, prefix: path + ".")
        case .writtenBook(let path) where name == "pages":
            return .writtenPages(path + ".pages")
        case .text(let path, let filterable):
            if name.isEmpty && previousFields.count == 1 { return context }
            if filterable && previousFields["raw"] != nil {
                return name == "raw" || name == "filtered" ? .text(path + "." + name) : nil
            }
            switch name {
            case "extra": return .text(path + ".extra")
            case "with" where previousFields["translate"]?.text != nil: return .text(path + ".with")
            case "separator" where previousFields["selector"]?.text != nil || previousFields["nbt"]?.text != nil:
                return .text(path + ".separator")
            case "hoverEvent", "hover_event": return .textHover(path + "." + name)
            default: return nil
            }
        case .textHover(let path):
            guard name == "contents" || name == "value", previousFields["action"]?.text?.minecraftPath == "show_text" else { return nil }
            return .text(path + "." + name)
        default: return nil
        }
    }

    private static func trialSpawnerListContext(for name: String, prefix: String) -> NBTTypeContext? {
        switch name {
        case "spawn_potentials": return .listEntries(field: prefix + name, identity: .spawnPotential)
        case "loot_tables_to_eject": return .listEntries(field: prefix + name, identity: .spawnLootTable)
        default: return nil
        }
    }

    private static func itemComponentContext(for name: String, tag: UInt8) -> NBTTypeContext? {
        let component = name.minecraftPath
        let path = "minecraft:" + component
        switch component {
        case "custom_data": return .customData
        case "entity_data": return .entity()
        case "container": return .inventory(slotKey: "slot")
        case "charged_projectiles", "bundle_contents": return .listEntries(field: path, identity: .item)
        case "bees": return .beeOccupants(field: path, entityKey: "entity_data")
        case "banner_patterns": return .listEntries(field: path, identity: nil)
        case "attribute_modifiers":
            return tag == 10
                ? .listField(key: "modifiers", path: path + ".modifiers", identity: .attributeModifier)
                : .listEntries(field: path, identity: .attributeModifier)
        case "potion_contents": return .listField(key: "custom_effects", path: path + ".custom_effects", identity: .resourceID)
        case "suspicious_stew_effects": return .listEntries(field: path, identity: .resourceID)
        case "food": return .listField(key: "effects", path: path + ".effects", identity: .foodEffect)
        case "consumable": return .listField(key: "on_consume_effects", path: path + ".on_consume_effects", identity: .consumeEffect)
        case "death_protection": return .listField(key: "death_effects", path: path + ".death_effects", identity: .consumeEffect)
        case "fireworks": return .listField(key: "explosions", path: path + ".explosions", identity: nil)
        case "can_break", "can_place_on":
            return tag == 10 ? .listField(key: "predicates", path: path + ".predicates", identity: nil) : .listEntries(field: path, identity: nil)
        case "tool": return .listField(key: "rules", path: path + ".rules", identity: nil)
        case "writable_book_content": return .listField(key: "pages", path: path + ".pages", identity: nil)
        case "written_book_content": return .writtenBook(path)
        case "custom_name", "item_name", "lore": return .text(path)
        case "profile": return .listField(key: "properties", path: path + ".properties", identity: .profileProperty)
        default: return nil
        }
    }

    func accept(_ value: NBT) {
        if let name { fields[name] = value } else { items.append(value) }
    }

    func result() -> NBT { compound ? .compound(fields) : .list(type: tag, items) }

    private static func isLegacyBannerItem(_ id: String) -> Bool {
        if id == "minecraft:shield" || id == "shield" { return true }
        guard id.hasSuffix("_banner"), !id.hasSuffix("_wall_banner") else { return false }
        return ResourceIdentifier(id).namespace == "minecraft"
    }

    private static func hasInventoryTypeRisk(_ values: [NBT], old: [NBT]) -> Bool {
        if old.contains(where: hasTypedEmptyLists) { return true }
        return values.contains(where: hasEmptyList) && old.contains(where: hasListType)
            && listTypeAgreement(for: values, from: old) == .ambiguous
    }

    private static func matchListEntries(_ values: [NBT], old: [NBT], field: String, identity: NBTListIdentity?) throws -> [NBT?]? {
        guard values.contains(where: hasEmptyList), old.contains(where: hasListType) else { return nil }
        var matches = [NBT?](repeating: nil, count: values.count)
        var used = Set<Int>()
        var withoutBaseline = Set<Int>()
        func pair(_ targets: [Int], from sources: [Int], identicalText: Bool) throws {
            guard let first = sources.first else { return }
            let sameOccurrences = identicalText && targets.count == sources.count
            let equivalentSources = targets.count <= sources.count && sources.dropFirst().allSatisfy { old[$0] == old[first] }
            if !sameOccurrences, !equivalentSources {
                guard targets.contains(where: { hasEmptyList(values[$0]) }), sources.contains(where: { hasListType(old[$0]) }) else { return }
                switch listTypeAgreement(for: targets.map { values[$0] }, from: sources.map { old[$0] }) {
                case .irrelevant:
                    withoutBaseline.formUnion(targets)
                    used.formUnion(sources.prefix(targets.count))
                    return
                case .shared:
                    break
                case .ambiguous:
                    throw WorldError.invalid(
                        "Cannot preserve empty NBT list types after ambiguous changes to \(field). Review the original entries before applying."
                    )
                }
            }
            for (target, source) in zip(targets, sources) {
                matches[target] = old[source]
                used.insert(source)
            }
        }
        let oldText = try Dictionary(grouping: old.indices) { try NBTString(SNBT.encode(old[$0])) }
        let currentText = try Dictionary(grouping: values.indices) { try NBTString(SNBT.encode(values[$0])) }
        for (text, indices) in currentText {
            try pair(indices, from: oldText[text] ?? [], identicalText: true)
        }
        let remainingOld = Dictionary(grouping: old.indices.filter { !used.contains($0) }) { identity?.key(for: old[$0]) }
        let remainingCurrent = Dictionary(grouping: values.indices.filter { matches[$0] == nil && !withoutBaseline.contains($0) }) {
            identity?.key(for: values[$0])
        }
        for (id, indices) in remainingCurrent {
            try pair(indices, from: remainingOld[id] ?? [], identicalText: false)
        }
        return matches
    }

    private enum ListTypeAgreement: Equatable { case irrelevant, shared, ambiguous }

    private struct ListPathStep: Hashable {
        let parent: Int
        let field: NBTString?
    }

    private static func listTypeAgreement(for targets: [NBT], from sources: [NBT]) -> ListTypeAgreement {
        var paths: [ListPathStep: Int] = [:]
        var requested = Set<Int>()
        for target in targets {
            _ = containsListAtPath(
                target,
                child: { step in
                    if let id = paths[step] { return id }
                    let id = paths.count + 1
                    paths[step] = id
                    return id
                }
            ) { path, _, empty, _ in
                if empty { requested.insert(path) }
                return false
            }
        }
        var known: [Int: (tag: UInt8, sources: Int)] = [:]
        for source in sources {
            let conflict = containsListAtPath(source, child: { paths[$0] }) { path, tag, _, insideList in
                guard tag != 0, requested.contains(path) else { return false }
                let existing = known[path, default: (tag, 0)]
                if insideList || existing.tag != tag { return true }
                known[path] = (tag, existing.sources + 1)
                return false
            }
            if conflict { return .ambiguous }
        }
        if known.isEmpty { return .irrelevant }
        if targets.count <= sources.count, known.values.allSatisfy({ $0.sources == sources.count }) { return .shared }
        return .ambiguous
    }

    private static func containsListAtPath(
        _ value: NBT, child: (ListPathStep) -> Int?,
        matching: (_ path: Int, _ tag: UInt8, _ empty: Bool, _ insideList: Bool) -> Bool
    ) -> Bool {
        if case .list(let tag, let items) = value, matching(0, tag, items.isEmpty, false) { return true }
        var stack = [(cursor: NBTChildCursor(value, depth: 0), path: 0, insideList: false)]
        while let index = stack.indices.last {
            guard let (field, node) = stack[index].cursor.next() else {
                stack.removeLast()
                continue
            }
            switch node {
            case .compound, .list: break
            default: continue
            }
            let insideList = stack[index].insideList || field == nil
            guard let path = child(ListPathStep(parent: stack[index].path, field: field.map(NBTString.init))) else { continue }
            if case .list(let tag, let items) = node, matching(path, tag, items.isEmpty, insideList) { return true }
            stack.append((NBTChildCursor(node, depth: stack.count), path, insideList))
        }
        return false
    }

    private enum EntityKey: Hashable {
        case uuid(EntityIdentity)
        case location(String, SIMD3<Double>)
        case kind(String)
    }

    private static func matchEntities(_ values: [NBT], old: [NBT]) throws -> [NBT?] {
        func keys(_ value: NBT) -> [EntityKey] {
            if let identity = EntityIdentity(value) { return [.uuid(identity)] }
            guard let name = value["id"]?.text else { return [] }
            var keys: [EntityKey] = [.kind(name)]
            if let position = try? EntityTree.position(value) { keys.insert(.location(name, position), at: 0) }
            return keys
        }
        let previous = old.map(keys)
        let current = values.map(keys)
        var sources: [EntityKey: [Int]] = [:]
        var counts: [EntityKey: Int] = [:]
        for (index, keys) in previous.enumerated() { for key in keys { sources[key, default: []].append(index) } }
        for keys in current { for key in keys { counts[key, default: 0] += 1 } }
        let ambiguous = WorldError.invalid(
            "Cannot preserve empty NBT list types after ambiguous entity changes. Keep unique UUIDs or review the typed fields before applying.")
        var unchanged: Bool?
        var typed: Bool?
        var used = Set<Int>()
        var unresolved: [EntityKey: [Int]] = [:]
        var restored = try values.indices.map { index -> NBT? in
            for key in current[index] {
                if case .kind = key, values.count != 1 || old.count != 1 { continue }
                if counts[key] == 1, let matches = sources[key], matches.count == 1 {
                    let source = matches[0]
                    used.insert(source)
                    return old[source]
                }
            }
            if let identity = EntityIdentity(values[index]), counts[.uuid(identity)] == 1, (sources[.uuid(identity)]?.count ?? 0) == 0 { return nil }
            if !current[index].isEmpty, current[index].allSatisfy({ sources[$0] == nil }) { return nil }
            if unchanged == nil {
                unchanged = try NBTString(SNBT.encode(.list(type: 10, values))) == NBTString(SNBT.encode(.list(type: 10, old)))
            }
            if unchanged == true { return old[index] }
            if typed == nil { typed = old.contains(where: hasTypedEmptyLists) }
            guard typed != true else { throw ambiguous }
            if let key = current[index].last { unresolved[key, default: []].append(index) }
            return nil
        }
        for (key, targets) in unresolved {
            guard targets.contains(where: { hasEmptyList(values[$0]) }) else { continue }
            let candidates = sources[key, default: []].filter { !used.contains($0) }.map { old[$0] }
            guard candidates.contains(where: hasListType) else { continue }
            switch listTypeAgreement(for: targets.map { values[$0] }, from: candidates) {
            case .irrelevant: continue
            case .shared:
                for (index, candidate) in zip(targets, candidates) { restored[index] = candidate }
            case .ambiguous: throw ambiguous
            }
        }
        return restored
    }

    private static func hasEmptyList(_ value: NBT) -> Bool {
        containsList(value) { _, isEmpty in isEmpty }
    }

    private static func hasListType(_ value: NBT) -> Bool {
        containsList(value) { type, _ in type != 0 }
    }

    private static func hasTypedEmptyLists(_ value: NBT) -> Bool {
        containsList(value) { type, isEmpty in type != 0 && isEmpty }
    }

    private static func containsList(_ value: NBT, matching: (UInt8, Bool) -> Bool) -> Bool {
        var stack = [NBTChildCursor(value, depth: 0)]
        while !stack.isEmpty {
            guard let (_, node) = stack[stack.count - 1].next() else {
                stack.removeLast()
                continue
            }
            if case .list(let type, let values) = node, matching(type, values.isEmpty) { return true }
            switch node {
            case .compound, .list: stack.append(NBTChildCursor(node, depth: stack.count))
            default: break
            }
        }
        return false
    }
}
