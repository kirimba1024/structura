import Foundation

package struct EntityPatch: Sendable {
    package let before: [NBT]
    package let after: [NBT]
    package let scoped: Bool
    package var selected = false

    package init(before: [NBT], after: [NBT], scoped: Bool, selected: Bool = false) {
        self.before = before
        self.after = after
        self.scoped = scoped
        self.selected = selected
    }

    package func applying(to roots: [NBT]) throws -> [NBT] {
        if selected { return try replacingSelected(in: roots) }
        let reason = "Creatures changed after the preview. Nothing was applied; prepare the edit again"
        guard scoped else {
            guard roots == before else { throw WorldError.invalid(reason) }
            return after
        }
        guard let current = EntityIdentity.indexed(roots), let expected = EntityIdentity.indexed(before),
            let replacements = EntityIdentity.indexed(after)
        else { throw WorldError.invalid(reason) }
        let touched = Set(expected.keys).union(replacements.keys)
        for identity in touched where current[identity] != expected[identity] { throw WorldError.invalid(reason) }
        var result: [NBT] = []
        for node in roots {
            let identity = EntityIdentity(node)!
            if touched.contains(identity) {
                if let replacement = replacements[identity] { result.append(replacement) }
            } else {
                result.append(node)
            }
        }
        for node in after where current[EntityIdentity(node)!] == nil { result.append(node) }
        guard EntityIdentity.indexed(result) != nil else { throw WorldError.invalid(reason) }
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
}
