import Foundation
import WorldModel

package enum JavaPaletteWrite {
    package static func preservingEntries(_ entries: [NBT], original: [NBT]) throws -> [NBT] {
        var records: [BlockState: NBT] = [:]
        var ambiguous = Set<BlockState>()
        for entry in original {
            let state = try StructureFormat.state(entry)
            if let previous = records[state], previous != entry { ambiguous.insert(state) }
            records[state] = entry
        }
        return try entries.map { entry in
            let state = try StructureFormat.state(entry)
            guard !ambiguous.contains(state) else { throw WorldError.invalid("Cannot preserve ambiguous block palette metadata") }
            return records[state] ?? entry
        }
    }

    package static func preservingVariants(_ output: NBT, original: NBT, originalBlocks: [String: NBT], paletteIndex: Int = 0) throws -> NBT {
        guard let variants = original["palettes"]?.items else {
            guard case .compound(var fields) = output, case .list(10, let entries)? = fields["palette"] else { return output }
            fields["palette"] = .list(type: 10, try preservingEntries(entries, original: original["palette"]?.items ?? []))
            return .compound(fields)
        }
        guard case .compound(var fields) = output, !variants.isEmpty else { throw WorldError.invalid("Invalid alternate palettes") }
        var palettes = variants.map(\.items)
        guard palettes.indices.contains(paletteIndex), let count = palettes.first?.count, count > 0,
            palettes.allSatisfy({ $0.count == count })
        else { throw WorldError.invalid("Invalid selected palette") }
        var states = try palettes.map { try $0.map(StructureFormat.state) }
        let fresh = try (output["palette"]?.items ?? []).map(StructureFormat.state)
        var tuples: [[BlockState]: Int] = [:]
        for index in 0..<count { tuples[states.map { $0[index] }] = index }
        fields["blocks"] = .list(
            type: 10,
            try (output["blocks"]?.items ?? []).map { block in
                guard case .compound(var record) = block, let index = block["state"]?.integer, fresh.indices.contains(index) else {
                    throw WorldError.invalid("Invalid generated palette reference")
                }
                let key = block["pos"]?.items.compactMap(\.integer).map(String.init).joined(separator: ",") ?? ""
                let state = fresh[index]
                let old = originalBlocks[key]?["state"]?.integer
                var tuple = [BlockState](repeating: state, count: palettes.count)
                if let old, states[0].indices.contains(old) {
                    tuple = states.map { $0[old] }
                    tuple[paletteIndex] = state
                }
                let target: Int
                if let old, states[0].indices.contains(old), states.map({ $0[old] }) == tuple {
                    target = old
                } else if let existing = tuples[tuple] {
                    target = existing
                } else {
                    guard states[0].count < 65536 else { throw WorldError.invalid("Alternate palettes exceed 65,536 entries") }
                    target = states[0].count
                    tuples[tuple] = target
                    for i in palettes.indices {
                        palettes[i].append(tuple[i].nbt)
                        states[i].append(tuple[i])
                    }
                }
                record["state"] = .int(Int32(target))
                return .compound(record)
            })
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, palettes.map { .list(type: 10, $0) })
        return .compound(fields)
    }
}
