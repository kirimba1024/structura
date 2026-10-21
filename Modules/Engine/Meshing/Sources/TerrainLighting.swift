import Minecraft
import Assets
import WorldModel

package enum TerrainLighting {
    private static let normals = SectionHalo.neighbors
    private static let samples: [[SIMD3<Int>]] = (0..<6).map { face in
        let axis = face / 2
        let tangents = axis == 0 ? [1, 2] : axis == 1 ? [0, 2] : [0, 1]
        let strides = SectionHalo.strides
        return ModelGeometry.points(face, lo: .zero, hi: SIMD3(repeating: 1)).map { point in
            let a = strides[tangents[0]] * (point[tangents[0]] == 0 ? -1 : 1)
            let b = strides[tangents[1]] * (point[tangents[1]] == 0 ? -1 : 1)
            return SIMD3(a, b, a + b)
        }
    }

    package static func halo(column: ChunkColumn, neighbors: [ColumnAddress: ChunkColumn], section: Int) -> [UInt16] {
        guard column.light != nil || neighbors.values.contains(where: { $0.light != nil }) else { return [] }
        var values = [UInt16](repeating: 0, count: SectionHalo.cells)
        for y in (-SectionHalo.border)...ChunkLayout.side {
            for z in (-SectionHalo.border)...ChunkLayout.side {
                for x in (-SectionHalo.border)...ChunkLayout.side {
                    let address = column.address.offset(x < 0 ? -1 : x > ChunkLayout.localMask ? 1 : 0, z < 0 ? -1 : z > ChunkLayout.localMask ? 1 : 0)
                    let source = address == column.address ? column : neighbors[address]
                    if let value = source?.savedLight(x: x, y: section * ChunkLayout.side + y, z: z) {
                        values[x + SectionHalo.border + (z + SectionHalo.border) * SectionHalo.side + (y + SectionHalo.border) * SectionHalo.layer] = UInt16(value) | 256
                    }
                }
            }
        }
        return values
    }

    package static func packed(
        face: Int, center: Int, light: [UInt16], halo: [UInt32], solid: [Bool], boundary: Bool = true, corners: SIMD4<UInt8> = SIMD4(0, 1, 2, 3)
    ) -> UInt32? {
        guard !light.isEmpty else { return nil }
        let outside = face < 6 && boundary ? center + normals[face] : center
        var base = light[outside]
        guard base & 256 != 0 else { return nil }
        if light[center] & 256 != 0 {
            base = 256 | max(base >> 4 & 15, light[center] >> 4 & 15) << 4 | max(base & 15, light[center] & 15)
        }
        guard face < 6, boundary else { return UInt32(base & 255) * 0x0101_0101 }
        var result: UInt32 = 0
        for corner in 0..<4 {
            let offsets = samples[face][Int(corners[corner])]
            let a = outside + offsets.x
            let b = outside + offsets.y
            let c = outside + offsets.z
            let sideA = solid[Int(halo[a])]
            let sideB = solid[Int(halo[b])]
            let first = sideA || light[a] & 256 == 0 ? base : light[a]
            let second = sideB || light[b] & 256 == 0 ? base : light[b]
            let diagonal = sideA && sideB || light[c] & 256 == 0 ? base : light[c]
            let sky = ((base >> 4 & 15) + (first >> 4 & 15) + (second >> 4 & 15) + (diagonal >> 4 & 15) + 2) / 4
            let block = ((base & 15) + (first & 15) + (second & 15) + (diagonal & 15) + 2) / 4
            result |= UInt32(sky << 4 | block) << (corner * 8)
        }
        return result
    }

    package static func uniform(_ value: UInt32) -> Bool { value == (value & 255) * 0x0101_0101 }
}
