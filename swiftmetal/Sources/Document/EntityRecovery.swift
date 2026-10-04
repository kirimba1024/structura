import Foundation

enum EntityRecovery {
    static func patches(from base: [ColumnAddress: [WorldEntity]],to desired: [ColumnAddress: [WorldEntity]],
                        over columns: [ColumnAddress: ChunkColumn],choice: RecoveryChoice,
                        conflicts: inout RecoveryConflicts) throws -> [ColumnAddress: EntityPatch] {
        let addresses = Set(base.keys).union(desired.keys).sorted()
        guard !addresses.isEmpty else { return [:] }
        let old = try addresses.flatMap { try EntityTree.roots(base[$0] ?? []) }
        let wanted = try addresses.flatMap { try EntityTree.roots(desired[$0] ?? []) }
        let roots = try columns.keys.sorted().flatMap { try EntityTree.roots(columns[$0]!.entities) }
        guard let previous = EntityIdentity.indexed(old),let next = EntityIdentity.indexed(wanted),
              let current = EntityIdentity.indexed(roots) else {
            return try wholeColumns(from: base,to: desired,over: columns,choice: choice,conflicts: &conflicts)
        }
        var before: [ColumnAddress: [NBT]] = [:],after: [ColumnAddress: [NBT]] = [:]
        let ordered = old.map { EntityIdentity($0)! }+wanted.compactMap { node in
            let identity = EntityIdentity(node)!
            return previous[identity] == nil ? identity : nil
        }
        for identity in ordered {
            let a = previous[identity],b = next[identity],world = current[identity]
            guard a != b,world != b else { continue }
            if world != a {
                conflicts.creatures += 1
                if choice == .requireAgreement { throw WorldError.invalid("Recovery conflict: creatures with the same UUID changed in both the world and draft. Nothing was recovered; the draft is still in Recover") }
                if choice == .keepWorld { continue }
            }
            if let world { before[try EntityTree.block(world).column,default: []].append(world) }
            if let b { after[try EntityTree.block(b).column,default: []].append(b) }
        }
        return Set(before.keys).union(after.keys).reduce(into: [:]) { result,address in
            result[address] = EntityPatch(before: before[address] ?? [],after: after[address] ?? [],scoped: true)
        }
    }

    private static func wholeColumns(from base: [ColumnAddress: [WorldEntity]],to desired: [ColumnAddress: [WorldEntity]],
                                     over columns: [ColumnAddress: ChunkColumn],choice: RecoveryChoice,
                                     conflicts: inout RecoveryConflicts) throws -> [ColumnAddress: EntityPatch] {
        var result: [ColumnAddress: EntityPatch] = [:]
        for address in Set(base.keys).union(desired.keys).sorted() {
            let old = try EntityTree.roots(base[address] ?? []),wanted = try EntityTree.roots(desired[address] ?? [])
            let current = try EntityTree.roots(columns[address]!.entities)
            guard old != wanted,current != wanted else { continue }
            if current != old {
                conflicts.creatures += 1
                if choice == .requireAgreement { throw WorldError.invalid("Recovery conflict: creatures in chunk \(address.x), \(address.z) have missing or repeated UUIDs and changed in both the world and draft. Nothing was recovered; the draft is still in Recover") }
                if choice == .keepWorld { continue }
            }
            result[address] = EntityPatch(before: current,after: wanted,scoped: false)
        }
        return result
    }
}
