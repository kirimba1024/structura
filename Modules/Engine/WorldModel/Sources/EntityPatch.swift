import Foundation

package struct EntityPatch: Sendable {
    private enum Key: Hashable {
        case identified(EntityIdentity)
        case anonymous(NBT)

        init(_ node: NBT) {
            if let identity = EntityIdentity(node) { self = .identified(identity) } else { self = .anonymous(node) }
        }
    }
    package let before: [NBT]
    package let after: [NBT]
    package let scoped: Bool
    package var selected = false
    package let version: EntityVersion?

    package init(before: [NBT], after: [NBT], scoped: Bool, selected: Bool = false, version: EntityVersion? = nil) {
        self.before = before
        self.after = after
        self.scoped = scoped
        self.selected = selected
        self.version = version
    }

    package func applying(to roots: [NBT]) throws -> [NBT] {
        if selected { return try replacingSelected(in: roots) }
        let reason = "Creatures changed after the preview. Nothing was applied; prepare the edit again"
        guard scoped else {
            guard roots == before else { throw WorldError.invalid(reason) }
            return after
        }
        func indexed(_ nodes: [NBT]) throws -> [Key: NBT] {
            var result: [Key: NBT] = [:]
            for node in nodes {
                guard result.updateValue(node, forKey: Key(node)) == nil else { throw WorldError.invalid(reason) }
            }
            return result
        }
        guard Self.distinctUUIDs(roots), Self.distinctUUIDs(before), Self.distinctUUIDs(after) else { throw WorldError.invalid(reason) }
        let keys = roots.map(Key.init)
        let current = Dictionary(grouping: zip(keys, roots), by: { $0.0 })
        let expected = try indexed(before)
        let replacements = try indexed(after)
        let touched = Set(expected.keys).union(replacements.keys)
        for key in touched {
            let matches = current[key] ?? []
            guard matches.count <= 1, matches.first?.1 == expected[key] else { throw WorldError.invalid(reason) }
        }
        var result: [NBT] = []
        for (key, node) in zip(keys, roots) {
            if touched.contains(key) {
                if let replacement = replacements[key] { result.append(replacement) }
            } else {
                result.append(node)
            }
        }
        for node in after where current[Key(node)] == nil { result.append(node) }
        guard Self.distinctUUIDs(result) else { throw WorldError.invalid(reason) }
        try WorldEntity.validateRoots(result)
        return result
    }

    private func replacingSelected(in roots: [NBT]) throws -> [NBT] {
        let reason = "The selected entity changed. Nothing was applied; select it again"
        guard before.count == 1, after.count <= 1 else { throw WorldError.invalid(reason) }
        let original = before[0]
        let identity = EntityIdentity(original)
        var matches = 0
        func replace(_ node: NBT) throws -> NBT? {
            if identity.map({ EntityIdentity(node) == $0 }) ?? (node == original) {
                guard node == original else { throw WorldError.invalid(reason) }
                matches += 1
                return after.first
            }
            guard case .compound(var fields) = node, let passengers = fields["Passengers"] else { return node }
            fields["Passengers"] = .list(type: 10, try passengers.compounds("Passengers").compactMap(replace))
            return .compound(fields)
        }
        let result = try roots.compactMap(replace)
        guard matches == 1 else { throw WorldError.invalid(reason) }
        try WorldEntity.validateRoots(result)
        return result
    }

    private static func distinctUUIDs(_ roots: [NBT]) -> Bool {
        var seen = Set<EntityIdentity>()
        func visit(_ node: NBT) -> Bool {
            if let identity = EntityIdentity(node), !seen.insert(identity).inserted { return false }
            return (node["Passengers"]?.items ?? []).allSatisfy(visit)
        }
        return roots.allSatisfy(visit)
    }
}
