import Foundation
import WorldModel

package enum JavaPaletteWrite {
    private struct Entries {
        var records: [BlockState: NBT] = [:]
        var ambiguous = Set<BlockState>()

        init(_ original: [NBT]) throws {
            for entry in original {
                let state = try StructureFormat.state(entry)
                if let previous = records[state], previous != entry { ambiguous.insert(state) }
                records[state] = entry
            }
        }

        func preserving(_ entry: NBT, for state: BlockState) throws -> NBT {
            guard !ambiguous.contains(state) else { throw WorldError.invalid("Cannot preserve ambiguous block palette metadata") }
            return records[state] ?? entry
        }
    }

    package static func preservingEntries(_ entries: [NBT], original: [NBT]) throws -> [NBT] {
        let previous = try Entries(original)
        return try entries.map { try previous.preserving($0, for: StructureFormat.state($0)) }
    }

    package static func preservingVariants(
        _ output: NBT, original: NBT, originalBlocks: [String: NBT], paletteIndex: Int = 0, offset: BlockPosition = .zero
    ) throws -> NBT {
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
        let states = try palettes.map { try $0.map(StructureFormat.state) }
        let entries = output["palette"]?.items ?? []
        let fresh = try entries.map(StructureFormat.state)
        let previous = try Entries(palettes[paletteIndex])
        let currentBounds = try bounds(output)
        let originalBounds = try bounds(original, at: offset)
        var retained = 0
        if palettes.count > 1 {
            for block in originalBlocks.values {
                if currentBounds.contains(try position(block) + offset) {
                    retained += 1
                } else {
                    guard let index = block["state"]?.integer, (0..<count).contains(index), case .compound(let record) = block,
                        record.keys.allSatisfy({ $0 == "pos" || $0 == "state" }),
                        palettes.indices.filter({ $0 != paletteIndex }).allSatisfy({ palettes[$0][index] == BlockState.air.nbt })
                    else { throw WorldError.invalid("This edit would remove blocks or metadata from another palette") }
                }
            }
        }
        var tuples: [[NBT]: Int] = [:]
        var compatible: [[NBT]: NBT] = [:]
        var ambiguous = Set<[NBT]>()
        for index in 0..<count {
            let tuple = palettes.map { $0[index] }
            tuples[tuple] = index
            var key = tuple
            key[paletteIndex] = states[paletteIndex][index].nbt
            if let entry = compatible[key], entry != tuple[paletteIndex] { ambiguous.insert(key) }
            compatible[key] = tuple[paletteIndex]
        }
        func preserving(_ entry: NBT, for state: BlockState, beside tuple: [NBT]) throws -> NBT {
            var key = tuple
            key[paletteIndex] = state.nbt
            guard !ambiguous.contains(key) else { throw WorldError.invalid("Cannot preserve ambiguous block palette metadata") }
            return try compatible[key] ?? previous.preserving(entry, for: state)
        }
        var matched = 0
        fields["blocks"] = .list(
            type: 10,
            try (output["blocks"]?.items ?? []).map { block in
                guard case .compound(var record) = block, let index = block["state"]?.integer, fresh.indices.contains(index) else {
                    throw WorldError.invalid("Invalid generated palette reference")
                }
                let point = try position(block)
                let key = [point.x, point.y, point.z].map(String.init).joined(separator: ",")
                let state = fresh[index]
                let originalBlock = originalBlocks[key]
                let old = originalBlock?["state"]?.integer
                var tuple: [NBT]
                if let old, let originalBlock {
                    guard (0..<count).contains(old) else { throw WorldError.invalid("Invalid original palette reference") }
                    matched += 1
                    tuple = palettes.map { $0[old] }
                    if states[paletteIndex][old] != state { tuple[paletteIndex] = try preserving(entries[index], for: state, beside: tuple) }
                    if palettes.count > 1 {
                        record["nbt"] = try preservingSharedNBT(
                            block, original: originalBlock, at: point, state: state, dataVersion: original["DataVersion"]?.integer)
                    }
                } else {
                    if palettes.count > 1 {
                        guard !originalBounds.contains(point), block["nbt"] == nil else {
                            throw WorldError.invalid("This edit would add blocks or block NBT to another palette")
                        }
                    }
                    tuple = Array(repeating: BlockState.air.nbt, count: palettes.count)
                    tuple[paletteIndex] = try preserving(entries[index], for: state, beside: tuple)
                }
                let target: Int
                if let old, palettes.map({ $0[old] }) == tuple {
                    target = old
                } else if let existing = tuples[tuple] {
                    target = existing
                } else {
                    guard palettes[0].count < 65536 else { throw WorldError.invalid("Alternate palettes exceed 65,536 entries") }
                    target = palettes[0].count
                    tuples[tuple] = target
                    for i in palettes.indices {
                        palettes[i].append(tuple[i])
                    }
                }
                record["state"] = .int(Int32(target))
                return .compound(record)
            })
        guard palettes.count == 1 || matched == retained else {
            throw WorldError.invalid("This edit would remove blocks from another palette")
        }
        fields["palette"] = nil
        fields["palettes"] = .list(type: 9, palettes.map { .list(type: 10, $0) })
        return .compound(fields)
    }

    private static func position(_ block: NBT) throws -> BlockPosition {
        let values = block["pos"]?.items.compactMap(\.integer) ?? []
        guard values.count == 3 else { throw WorldError.invalid("Invalid structure block position") }
        return BlockPosition(x: values[0], y: values[1], z: values[2])
    }

    private static func bounds(_ root: NBT, at origin: BlockPosition = .zero) throws -> BlockSelection {
        let values = root["size"]?.items.compactMap(\.integer) ?? []
        guard values.count == 3 else { throw WorldError.invalid("Invalid structure dimensions") }
        let size = SIMD3(values[0], values[1], values[2])
        _ = try StructureFormat.volume(size)
        return BlockSelection(origin, origin + (size &- SIMD3(repeating: 1)))
    }

    private static func preservingSharedNBT(_ block: NBT, original: NBT, at target: BlockPosition, state: BlockState, dataVersion: Int?) throws -> NBT? {
        var preserved = original["nbt"]
        var accepted: NBT?
        if let nbt = preserved {
            let source = try position(original)
            let object = BlockEntity(position: source, data: BlockEntityType.completing(nbt, for: state)).moved(to: source)
            accepted = source == target ? object.data : try object.translated(by: target - source, dataVersion: dataVersion).data
            if source != target { preserved = try BlockEntity(position: source, data: nbt).translated(by: target - source, dataVersion: dataVersion).data }
        }
        guard accepted == block["nbt"] else { throw WorldError.invalid("This edit would change block NBT in another palette") }
        return preserved
    }
}
