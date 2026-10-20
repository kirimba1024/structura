import WorldModel
import Foundation

package enum JavaEntityRecords {
    private static let known: Set<String> = ["pos","blockPos","nbt"]
    private struct Record {
        let wrapper: NBT
        let node: NBT
        let digest: Data
    }

    package static func preserving(_ generated: NBT,from original: NBT,offset: SIMD3<Double>) throws -> NBT {
        let old = original["entities"]?.items ?? []
        guard old.contains(where: { hasExtraFields($0) }) else { return generated }
        var records: [Record] = []
        for wrapper in old {
            let moved = try EntityTree.translated([node(wrapper)],by: offset,dataVersion: original["DataVersion"]?.integer)[0]
            records.append(Record(wrapper: wrapper,node: moved,digest: try EntityTree.digest(moved)))
        }
        let fresh = generated["entities"]?.items ?? []
        let nodes = try fresh.map(node)
        var remaining = Set(records.indices)
        var matches: [Int: Int] = [:]
        for (index,value) in nodes.enumerated() {
            let digest = try EntityTree.digest(value)
            let exact = remaining.filter { records[$0].digest == digest }.sorted()
            let identified = EntityIdentity(value).map { identity in remaining.filter { EntityIdentity(records[$0].node) == identity } } ?? []
            let position = try EntityTree.position(value)
            let positioned = try remaining.filter {
                guard records[$0].node["id"] == value["id"] else { return false }
                return try EntityTree.position(records[$0].node) == position
            }
            if let match = exact.first ?? (identified.count == 1 ? identified.first : nil) ?? (positioned.count == 1 ? positioned.first : nil) {
                matches[index] = match; remaining.remove(match)
            }
        }
        for (index,value) in nodes.enumerated() where matches[index] == nil {
            let candidates = remaining.filter { records[$0].node["id"] == value["id"] }
            let unmatched = nodes.indices.filter { matches[$0] == nil && nodes[$0]["id"] == value["id"] }
            guard !candidates.contains(where: { hasExtraFields(records[$0].wrapper) }) || candidates.count == 1 && unmatched.count == 1 else {
                throw WorldError.invalid("Cannot preserve entity record metadata after an ambiguous edit; keep unique UUIDs")
            }
            if candidates.count == 1,unmatched.count == 1,let match = candidates.first { matches[index] = match; remaining.remove(match) }
        }
        guard case .compound(var fields) = generated else { throw WorldError.invalid("Invalid structure root") }
        fields["entities"] = .list(type: 10,fresh.enumerated().map { index,value in
            guard let match = matches[index],case .compound(var stored) = records[match].wrapper,case .compound(let updated) = value else { return value }
            stored.merge(updated) { _,new in new }
            return .compound(stored)
        })
        return .compound(fields)
    }

    package static func hasExtraFields(_ wrapper: NBT) -> Bool {
        guard case .compound(let fields) = wrapper else { return false }
        return !Set(fields.keys).subtracting(known).isEmpty
    }

    private static func node(_ wrapper: NBT) throws -> NBT {
        guard case .compound(var fields)? = wrapper["nbt"],let position = wrapper["pos"] else { throw WorldError.invalid("Invalid structure entity record") }
        fields["Pos"] = position
        return .compound(fields)
    }
}
