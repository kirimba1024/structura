import Assets
import Minecraft
import RenderStyle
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
        for dz in -1...1 {
            let lowZ = dz < 0 ? -SectionHalo.border : dz == 0 ? 0 : ChunkLayout.side
            let highZ = dz < 0 ? 0 : dz == 0 ? ChunkLayout.side : ChunkLayout.side + SectionHalo.border
            for dx in -1...1 {
                let address = column.address.offset(dx, dz)
                guard let source = address == column.address ? column : neighbors[address] else { continue }
                let lowX = dx < 0 ? -SectionHalo.border : dx == 0 ? 0 : ChunkLayout.side
                let highX = dx < 0 ? 0 : dx == 0 ? ChunkLayout.side : ChunkLayout.side + SectionHalo.border
                for dy in -1...1 {
                    guard let light = source.savedLight(in: section + dy) else { continue }
                    let lowY = dy < 0 ? -SectionHalo.border : dy == 0 ? 0 : ChunkLayout.side
                    let highY = dy < 0 ? 0 : dy == 0 ? ChunkLayout.side : ChunkLayout.side + SectionHalo.border
                    for y in lowY..<highY {
                        let layer = (y & ChunkLayout.localMask) * ChunkLayout.layer
                        let target = (y + SectionHalo.border) * SectionHalo.layer
                        for z in lowZ..<highZ {
                            let row = layer + (z & ChunkLayout.localMask) * ChunkLayout.side
                            let start = target + (z + SectionHalo.border) * SectionHalo.side + SectionHalo.border
                            for x in lowX..<highX {
                                values[start + x] = UInt16(light.sample(row + (x & ChunkLayout.localMask))) | 256
                            }
                        }
                    }
                }
            }
        }
        return values
    }

    package static func packed(
        face: Int, center: Int, light: [UInt16], halo: [UInt32], solid: [Bool], boundary: Bool = true,
        corners: SIMD4<UInt8> = SIMD4(0, 1, 2, 3), coordinates: [SIMD2<Float>]? = nil, smooth: Bool = true
    ) -> UInt32? {
        guard !light.isEmpty else { return nil }
        let outside = face < 6 && boundary ? center + normals[face] : center
        let base = light[outside]
        guard base & 256 != 0 else { return nil }
        guard smooth else { return RenderUniformCornerLight(UInt32(base)) }
        guard face < 6, boundary || coordinates != nil else { return RenderUniformCornerLight(UInt32(base)) }
        var result: UInt32 = 0
        for corner in 0..<4 {
            let offsets = samples[face][coordinates == nil ? Int(corners[corner]) : corner]
            let a = outside + offsets.x
            let b = outside + offsets.y
            let c = outside + offsets.z
            let sideA = solid[Int(halo[a])]
            let sideB = solid[Int(halo[b])]
            let first = sideA ? 0 : cornerSample(light[a], base: base)
            let second = sideB ? 0 : cornerSample(light[b], base: base)
            let diagonal = sideA && sideB || solid[Int(halo[c])] ? 0 : cornerSample(light[c], base: base)
            let count = 1 + (first >> 8) + (second >> 8) + (diagonal >> 8)
            let sky = ((base >> 4 & 15) + (first >> 4 & 15) + (second >> 4 & 15) + (diagonal >> 4 & 15) + count / 2) / count
            let block = ((base & 15) + (first & 15) + (second & 15) + (diagonal & 15) + count / 2) / count
            result |= RenderPackCornerLight(UInt32(sky << 4 | block), UInt32(corner))
        }
        guard let coordinates else { return result }
        var interpolated: UInt32 = 0
        for corner in 0..<4 {
            let point = coordinates[corner]
            let weights = SIMD4((1 - point.x) * (1 - point.y), point.x * (1 - point.y), point.x * point.y, (1 - point.x) * point.y)
            var sky: Float = 0
            var block: Float = 0
            for sample in 0..<4 {
                let value = result >> (sample * 8)
                sky += Float(value >> 4 & 15) * weights[sample]
                block += Float(value & 15) * weights[sample]
            }
            interpolated |= RenderPackCornerLight(UInt32(sky.rounded()) << 4 | UInt32(block.rounded()), UInt32(corner))
        }
        return interpolated
    }

    package static func uniform(_ value: UInt32) -> Bool { value == RenderUniformCornerLight(value) }

    private static func cornerSample(_ value: UInt16, base: UInt16) -> UInt16 { value == 256 ? base : value }
}
