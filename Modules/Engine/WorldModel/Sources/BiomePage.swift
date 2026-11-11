import Foundation
import Minecraft

package struct BiomePage: Codable, Equatable, Sendable {
    package let palette: [String]
    package let indices: [UInt16]
    package func name(_ x: Int, _ y: Int, _ z: Int) -> String {
        let bx = (x & ChunkLayout.localMask) / ChunkLayout.biomeScale
        let by = (y & ChunkLayout.localMask) / ChunkLayout.biomeScale
        let bz = (z & ChunkLayout.localMask) / ChunkLayout.biomeScale
        return palette[Int(indices[bx + bz * ChunkLayout.biomeSide + by * ChunkLayout.biomeLayer])]
    }

    package static func read(_ node: NBT) throws -> Self {
        let palette = node["palette"]?.items.compactMap(\.text) ?? []
        guard !palette.isEmpty, palette.count <= ChunkLayout.biomeCells else { throw WorldError.invalid("Invalid biome palette") }
        let bits = max(1, Int.bitWidth - (palette.count - 1).leadingZeroBitCount)
        let perWord = UInt64.bitWidth / bits
        var indices = [UInt16](repeating: 0, count: ChunkLayout.biomeCells)
        if case .longs(let words)? = node["data"] {
            guard words.count == (ChunkLayout.biomeCells + perWord - 1) / perWord else { throw WorldError.invalid("Invalid packed biome array") }
            for i in indices.indices {
                let n = Int(words[i / perWord] >> (i % perWord * bits) & ((1 << bits) - 1))
                guard n < palette.count else { throw WorldError.invalid("Biome palette index out of range") }
                indices[i] = UInt16(n)
            }
        } else if palette.count > 1 {
            throw WorldError.invalid("Missing packed biomes")
        }
        return Self(palette: palette, indices: indices)
    }
    package init(palette: [String], indices: [UInt16]) {
        self.palette = palette
        self.indices = indices
    }
}
