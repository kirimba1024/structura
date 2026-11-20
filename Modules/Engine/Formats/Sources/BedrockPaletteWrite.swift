import WorldModel

package enum BedrockPaletteWrite {
    package static func preserving(
        _ generated: consuming NBT, original: NBT, source: BlockClipboard, updated: BlockClipboard, offset: SIMD3<Int>
    ) throws -> NBT {
        guard case .compound(var root) = consume generated,
            case .compound(var structure)? = root.removeValue(forKey: "structure"),
            case .compound(var palettes)? = structure.removeValue(forKey: "palette"),
            case .compound(var palette)? = palettes.removeValue(forKey: "default"),
            let previous = original["structure"]?["palette"]?["default"]?["block_palette"]?.items,
            let oldLayers = original["structure"]?["block_indices"]?.items,
            let fresh = palette["block_palette"]?.items,
            var freshLayers = structure.removeValue(forKey: "block_indices")?.items
        else { throw WorldError.invalid("Invalid Bedrock palette data") }
        var entries = previous
        var exact: [NBT: Int] = [:]
        var records: [BlockState: Set<NBT>] = [:]
        let oldStates = previous.map { try? BedrockStates.java($0) }
        let newStates = try fresh.map { try BedrockStates.java($0) }
        for (index, entry) in previous.enumerated() {
            if exact[entry] == nil { exact[entry] = index }
            if let state = oldStates[index] { records[state, default: []].insert(entry) }
        }
        var remapping: [Int: Int] = [:]
        func target(_ index: Int) throws -> Int {
            if let mapped = remapping[index] { return mapped }
            let entry = fresh[index]
            let mapped: Int
            if let match = exact[entry] {
                mapped = match
            } else if let candidates = records[newStates[index]], !candidates.isEmpty {
                guard candidates.count == 1, let match = candidates.first, let stored = exact[match] else {
                    throw WorldError.invalid("Cannot preserve ambiguous Bedrock palette metadata for a changed cell")
                }
                mapped = stored
            } else {
                guard entries.count < 65536 else { throw WorldError.invalid("Bedrock palette exceeds 65,536 entries") }
                mapped = entries.count
                entries.append(entry)
                exact[entry] = mapped
            }
            remapping[index] = mapped
            return mapped
        }
        var layers: [NBT] = []
        for layer in 0..<2 {
            let stored = freshLayers[layer]
            freshLayers[layer] = .list(type: 3, [])
            guard case .list(_, var indices) = consume stored else { throw WorldError.invalid("Invalid Bedrock block layer") }
            let oldIndices = oldLayers[layer].items
            for x in 0..<updated.size.x {
                for y in 0..<updated.size.y {
                    for z in 0..<updated.size.z {
                        let index = z + y * updated.size.z + x * updated.size.y * updated.size.z
                        if index & 4095 == 0 { try Task.checkCancellation() }
                        let point = BlockPosition(x: x - offset.x, y: y - offset.y, z: z - offset.z)
                        let inside =
                            point.x >= 0 && point.y >= 0 && point.z >= 0
                            && point.x < source.size.x && point.y < source.size.y && point.z < source.size.z
                        let oldIndex = inside ? oldIndices[point.z + point.y * source.size.z + point.x * source.size.y * source.size.z].integer! : -1
                        let freshIndex = indices[index].integer!
                        if inside, source.state(point) == updated.state(BlockPosition(x: x, y: y, z: z)) {
                            indices[index] = .int(Int32(oldIndex))
                        } else if freshIndex < 0 {
                            indices[index] = .int(-1)
                        } else if oldIndex >= 0, oldStates[oldIndex] == newStates[freshIndex] {
                            indices[index] = .int(Int32(oldIndex))
                        } else {
                            indices[index] = .int(Int32(try target(freshIndex)))
                        }
                    }
                }
            }
            layers.append(.list(type: 3, indices))
        }
        palette["block_palette"] = .list(type: 10, entries)
        palettes["default"] = .compound(palette)
        structure["palette"] = .compound(palettes)
        structure["block_indices"] = .list(type: 9, layers)
        root["structure"] = .compound(structure)
        return .compound(root)
    }
}
