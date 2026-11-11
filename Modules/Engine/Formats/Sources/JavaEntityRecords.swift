import Foundation
import WorldModel

package enum JavaEntityRecords {
    private static let known: Set<String> = ["pos", "blockPos", "nbt"]
    private struct Location: Hashable {
        let kind: NBT?
        let point: SIMD3<Double>
    }
    private struct Record {
        let wrapper: NBT
        let digest: Data
        let identity: EntityIdentity?
        let location: Location
        let extra: Bool

        init(_ wrapper: NBT, node: NBT, known: Set<String>) throws {
            self.wrapper = wrapper
            digest = try EntityTree.digest(node)
            identity = EntityIdentity(node)
            location = try Location(kind: node["id"], point: EntityTree.position(node))
            if case .compound(let fields) = wrapper { extra = !Set(fields.keys).subtracting(known).isEmpty } else { extra = false }
        }
    }

    package static func preserving(_ generated: NBT, from original: NBT, offset: SIMD3<Double>) throws -> NBT {
        let old = original["entities"]?.items ?? []
        guard old.contains(where: { hasExtraFields($0) }) else { return generated }
        let values = try preserving(generated["entities"]?.items ?? [], from: old, known: known, offset: offset) { wrapper, delta in
            try EntityTree.translated([node(wrapper)], by: delta, dataVersion: original["DataVersion"]?.integer)[0]
        }
        guard case .compound(var fields) = generated else { throw WorldError.invalid("Invalid structure root") }
        fields["entities"] = .list(type: 10, values)
        return .compound(fields)
    }

    package static func preserving(_ fresh: [NBT], from old: [NBT], known: Set<String>, offset: SIMD3<Double>, node: (NBT, SIMD3<Double>) throws -> NBT) throws
        -> [NBT]
    {
        guard
            old.contains(where: {
                if case .compound(let fields) = $0 { return !Set(fields.keys).subtracting(known).isEmpty }
                return false
            })
        else { return fresh }
        var records: [Record] = []
        for wrapper in old {
            records.append(try Record(wrapper, node: node(wrapper, offset), known: known))
        }
        let updated = try fresh.map { try Record($0, node: node($0, .zero), known: known) }
        var remaining = [Bool](repeating: true, count: records.count)
        var matches = [Int?](repeating: nil, count: updated.count)
        func match<Key: Hashable>(_ key: (Record) -> Key?, unique: Bool) {
            var groups: [Key: [Int]] = [:]
            for index in records.indices.reversed() where remaining[index] {
                if let value = key(records[index]) { groups[value, default: []].append(index) }
            }
            for index in updated.indices where matches[index] == nil {
                guard let value = key(updated[index]), let count = groups[value]?.count, count > 0, !unique || count == 1 else { continue }
                let stored = groups[value]!.removeLast()
                matches[index] = stored
                remaining[stored] = false
            }
        }
        match({ $0.digest }, unique: false)
        match({ $0.identity }, unique: true)
        match({ $0.identity == nil ? $0.location : nil }, unique: true)
        var candidates: [NBT?: [Int]] = [:]
        var unmatched: [NBT?: Int] = [:]
        var extras = Set<NBT?>()
        for index in records.indices where remaining[index] && records[index].identity == nil {
            let kind = records[index].location.kind
            candidates[kind, default: []].append(index)
            if records[index].extra { extras.insert(kind) }
        }
        for index in updated.indices where matches[index] == nil { unmatched[updated[index].location.kind, default: 0] += 1 }
        for index in updated.indices where matches[index] == nil {
            let kind = updated[index].location.kind
            let unique = candidates[kind]?.count == 1 && unmatched[kind] == 1
            guard !extras.contains(kind) || unique else {
                throw WorldError.invalid("Cannot preserve record metadata after an ambiguous edit; the original file was kept")
            }
            if unique {
                matches[index] = candidates[kind]!.removeLast()
                unmatched[kind] = 0
                extras.remove(kind)
            }
        }
        return fresh.enumerated().map { index, value in
            guard let match = matches[index], case .compound(var stored) = records[match].wrapper, case .compound(let updated) = value else { return value }
            stored.merge(updated) { _, new in new }
            return .compound(stored)
        }
    }

    package static func hasExtraFields(_ wrapper: NBT) -> Bool {
        guard case .compound(let fields) = wrapper else { return false }
        return !Set(fields.keys).subtracting(known).isEmpty
    }

    private static func node(_ wrapper: NBT) throws -> NBT {
        guard case .compound(var fields)? = wrapper["nbt"], let position = wrapper["pos"] else { throw WorldError.invalid("Invalid structure entity record") }
        fields["Pos"] = position
        return .compound(fields)
    }
}
