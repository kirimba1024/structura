import Foundation
import WorldModel

package enum SpongeBiomeWrite {
    package static func reframed(_ root: NBT, from source: SIMD3<Int>, to destination: SIMD3<Int>, offset: SIMD3<Int>) throws -> NBT {
        let version = root["Version"]?.integer
        guard version == 2 || version == 3 else { return root }
        let volume = version == 3
        let before = SIMD3(source.x, volume ? source.y : 1, source.z)
        let after = SIMD3(destination.x, volume ? destination.y : 1, destination.z)
        let shift = SIMD3(offset.x, volume ? offset.y : 0, offset.z)
        guard before != after || shift != .zero else { return root }
        guard case .compound(var fields) = root else { throw WorldError.invalid("Invalid Sponge biome container") }
        var container: NBTCompound
        if volume {
            guard let biomes = fields["Biomes"] else { return root }
            guard case .compound(let values) = biomes else { throw WorldError.invalid("Invalid Sponge biome container") }
            container = values
        } else {
            guard fields["BiomeData"] != nil || fields["BiomePalette"] != nil || fields["BiomePaletteMax"] != nil else { return root }
            container = fields
        }
        let dataKey = volume ? "Data" : "BiomeData"
        let paletteKey = volume ? "Palette" : "BiomePalette"
        guard case .bytes(let bytes)? = container[dataKey] else { throw WorldError.invalid("Missing Sponge biome data") }
        var palette: Set<UInt32>?
        if let entry = container[paletteKey] {
            guard case .compound(let entries) = entry, !entries.isEmpty else { throw WorldError.invalid("Invalid Sponge biome palette") }
            var indices: Set<UInt32> = []
            for value in entries.values {
                guard let index = value.integer, let id = UInt32(exactly: index), id <= UInt32(Int32.max), indices.insert(id).inserted else {
                    throw WorldError.invalid("Invalid Sponge biome palette index")
                }
            }
            palette = indices
        } else if volume {
            throw WorldError.invalid("Missing Sponge biome palette")
        }
        var maximum: UInt32?
        if !volume, let entry = container["BiomePaletteMax"] {
            guard let count = entry.integer, let limit = UInt32(exactly: count), limit > 0, limit <= UInt32(Int32.max),
                palette?.allSatisfy({ $0 < limit }) ?? true
            else {
                throw WorldError.invalid("Invalid Sponge biome palette maximum")
            }
            maximum = limit
        }
        let count = try StructureFormat.volume(before)
        let outputCount = try StructureFormat.volume(after)
        var indices: [UInt32] = []
        indices.reserveCapacity(count)
        var cursor = 0
        for _ in 0..<count {
            var index: UInt32 = 0
            var complete = false
            for bits in stride(from: 0, through: 28, by: 7) {
                guard cursor < bytes.count else { throw WorldError.invalid("Truncated Sponge biome data") }
                let byte = bytes[cursor]
                cursor += 1
                guard bits < 28 || byte < 8 else { throw WorldError.invalid("Invalid Sponge biome index") }
                index |= UInt32(byte & 127) << bits
                if byte < 128 {
                    complete = true
                    break
                }
            }
            guard complete, palette?.contains(index) ?? true, maximum.map({ index < $0 }) ?? true else {
                throw WorldError.invalid("Invalid Sponge biome index")
            }
            indices.append(index)
        }
        guard cursor == bytes.count else { throw WorldError.invalid("Trailing Sponge biome data") }
        func coordinate(_ value: Int, axis: Int) -> Int {
            if value < shift[axis] { return 0 }
            if shift[axis] <= value - (before[axis] - 1) { return before[axis] - 1 }
            return value - shift[axis]
        }
        var output = Data()
        output.reserveCapacity(outputCount)
        for y in 0..<after.y {
            let sourceY = coordinate(y, axis: 1)
            for z in 0..<after.z {
                let sourceZ = coordinate(z, axis: 2)
                for x in 0..<after.x {
                    let sourceX = coordinate(x, axis: 0)
                    var index = indices[sourceX + sourceZ * before.x + sourceY * before.x * before.z]
                    repeat {
                        let byte = UInt8(index & 127)
                        index >>= 7
                        output.append(index == 0 ? byte : byte | 128)
                    } while index > 0
                }
            }
        }
        container[dataKey] = .bytes(output)
        if volume { fields["Biomes"] = .compound(container) } else { fields = container }
        return .compound(fields)
    }
}
