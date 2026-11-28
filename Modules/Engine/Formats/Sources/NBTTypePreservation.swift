import WorldModel

package enum NBTTypePreservation {
    package static func restore(_ input: NBT, from original: NBT) throws -> NBT {
        var current: (NBT, NBT?, NBTTypeContext)? = (input, original, .ordered)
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
    case ordered
    case inventory(slotKey: String)
    case itemStacks(field: String)
    case entities, itemComponents, legacyCrossbowTag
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
                    if old.contains(where: Self.hasTypedEmptyLists), try NBTString(SNBT.encode(value)) != NBTString(SNBT.encode(original)) {
                        throw WorldError.invalid(
                            "Cannot preserve empty NBT list types after ambiguous inventory changes. Keep unique \(slotKey) values or review the typed fields before applying."
                        )
                    }
                }
            } else {
                slots = nil
            }
            switch kind {
            case .entities where type == 10 && oldType == 10: matchedEntries = try Self.matchEntities(values, old: old)
            case .itemStacks(let field) where type == 10 && oldType == 10:
                matchedEntries = try Self.matchItemStacks(values, old: old, field: field)
            default: matchedEntries = nil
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
            let childContext: NBTTypeContext
            switch name {
            case "Items", "Inventory", "EnderItems": childContext = .inventory(slotKey: "Slot")
            case "Entities", "Passengers": childContext = .entities
            case "components" where previousFields["id"]?.text != nil: childContext = .itemComponents
            case "minecraft:container" where context == .itemComponents: childContext = .inventory(slotKey: "slot")
            case "minecraft:charged_projectiles", "minecraft:bundle_contents":
                childContext = context == .itemComponents ? .itemStacks(field: name) : .ordered
            case "tag" where previousFields["id"]?.text == "minecraft:crossbow" && previousFields["Count"]?.integer != nil && previousFields["count"] == nil:
                childContext = .legacyCrossbowTag
            case "ChargedProjectiles" where context == .legacyCrossbowTag: childContext = .itemStacks(field: "tag.ChargedProjectiles")
            default: childContext = .ordered
            }
            return (value, previousFields[name], childContext)
        }
        if let slots { return (value, value[slots.key]?.integer.flatMap { slots.entries[$0] }, .ordered) }
        if let matchedEntries { return (value, matchedEntries[index], .ordered) }
        return (value, index < previousItems.count ? previousItems[index] : nil, .ordered)
    }

    func accept(_ value: NBT) {
        if let name { fields[name] = value } else { items.append(value) }
    }

    func result() -> NBT { compound ? .compound(fields) : .list(type: tag, items) }

    private static func matchItemStacks(_ values: [NBT], old: [NBT], field: String) throws -> [NBT?]? {
        func hasEmptyList(_ value: NBT) -> Bool { containsList(value) { _, isEmpty in isEmpty } }
        func hasListType(_ value: NBT) -> Bool { containsList(value) { type, _ in type != 0 } }
        guard values.contains(where: hasEmptyList), old.contains(where: hasListType) else { return nil }
        var matches = [NBT?](repeating: nil, count: values.count)
        var used = Set<Int>()
        func pair(_ targets: [Int], from sources: [Int], identicalText: Bool) throws {
            guard let first = sources.first else { return }
            let sameOccurrences = identicalText && targets.count == sources.count
            let equivalentSources = targets.count <= sources.count && sources.dropFirst().allSatisfy { old[$0] == old[first] }
            if sameOccurrences || equivalentSources {
                for (target, source) in zip(targets, sources) {
                    matches[target] = old[source]
                    used.insert(source)
                }
            } else if targets.contains(where: { hasEmptyList(values[$0]) }), sources.contains(where: { hasListType(old[$0]) }) {
                throw WorldError.invalid(
                    "Cannot preserve empty NBT list types after ambiguous changes to \(field). Review the original entries before applying."
                )
            }
        }
        let oldText = try Dictionary(grouping: old.indices) { try NBTString(SNBT.encode(old[$0])) }
        let currentText = try Dictionary(grouping: values.indices) { try NBTString(SNBT.encode(values[$0])) }
        for (text, indices) in currentText {
            try pair(indices, from: oldText[text] ?? [], identicalText: true)
        }
        let remainingOld = Dictionary(grouping: old.indices.filter { !used.contains($0) }) { old[$0]["id"]?.text.map(NBTString.init) }
        let remainingCurrent = Dictionary(grouping: values.indices.filter { matches[$0] == nil }) { values[$0]["id"]?.text.map(NBTString.init) }
        for (id, indices) in remainingCurrent {
            try pair(indices, from: remainingOld[id] ?? [], identicalText: false)
        }
        return matches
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
        var unchanged: Bool?
        var typed: Bool?
        return try values.indices.map { index in
            for key in current[index] {
                if case .kind = key, values.count != 1 || old.count != 1 { continue }
                if counts[key] == 1, let matches = sources[key], matches.count == 1 { return old[matches[0]] }
            }
            if let identity = EntityIdentity(values[index]), counts[.uuid(identity)] == 1, (sources[.uuid(identity)]?.count ?? 0) == 0 { return nil }
            if !current[index].isEmpty, current[index].allSatisfy({ sources[$0] == nil }) { return nil }
            if unchanged == nil { unchanged = try SNBT.encode(.list(type: 10, values)) == SNBT.encode(.list(type: 10, old)) }
            if unchanged == true { return old[index] }
            if typed == nil { typed = old.contains(where: hasTypedEmptyLists) }
            guard typed != true else {
                throw WorldError.invalid(
                    "Cannot preserve empty NBT list types after ambiguous entity changes. Keep unique UUIDs or review the typed fields before applying.")
            }
            return nil
        }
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
