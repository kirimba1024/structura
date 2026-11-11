import Foundation
import Minecraft
import RenderStyle
import Voxel
import WorldModel

package enum QuadMerge {
    private static let sectionBits = Int(RenderPositionYBits) - ChunkLayout.coordinateBits
    private static let sectionShift = Int(RenderPositionYShift) + ChunkLayout.coordinateBits
    private static let sectionMask = UInt32((1 << sectionBits) - 1)
    private static let sectionBias = Int(RenderPositionYBias) / ChunkLayout.side

    private struct Plane: Hashable {
        let surface: UInt32
        let tint: UInt32
        let shape: UInt32
        let light: UInt32
        let location: UInt32
    }

    package static func merge(_ input: [TerrainQuad]) -> [TerrainQuad] { merge(input, check: {}) }

    package static func merge(_ input: [TerrainQuad], check: @Sendable () throws -> Void) rethrows -> [TerrainQuad] {
        try check()
        guard !input.isEmpty else { return [] }
        var groups: [Plane: SIMD16<UInt16>] = [:]
        var output: [TerrainQuad] = []
        for (index, q) in input.enumerated() {
            if index & 1023 == 0 { try check() }
            let face = Int((q.surface >> RenderTerrainFaceShift) & RenderTerrainFaceMask)
            let flatFluid = (face == 2 || face == 3) && FluidSurface.flatHeight(q.shape) != nil
            guard face < 6, AmbientOcclusion.uniform(q.surface), q.savedLight == nil || TerrainLighting.uniform(q.light),
                q.shape == RenderCubeShape || (q.shape == RenderLegacyWaterShape && (face == 2 || face == 3)) || flatFluid
            else {
                output.append(q)
                continue
            }
            let x = Int(RenderPositionX(q.position))
            let z = Int(RenderPositionZ(q.position))
            let ly = Int(q.position >> RenderPositionYShift & UInt32(ChunkLayout.localMask))
            let u = face < 2 ? z : x
            let v = face < 2 || face > 3 ? ly : z
            let normal =
                face < 2 ? RenderPositionX(q.position) : face < 4 ? UInt32(RenderPositionY(q.position) + RenderPositionYBias) : RenderPositionZ(q.position)
            let key = Plane(
                surface: q.surface, tint: q.tint, shape: q.shape, light: q.light, location: normal << sectionBits | (q.position >> sectionShift & sectionMask))
            groups[key, default: .zero][v] |= UInt16(1) << u
        }
        for (index, entry) in groups.enumerated() {
            if index & 63 == 0 { try check() }
            let (plane, occupied) = entry
            var rows = occupied
            let face = Int(plane.surface >> RenderTerrainFaceShift & RenderTerrainFaceMask)
            let normal = Int(plane.location >> sectionBits) - (face == 2 || face == 3 ? Int(RenderPositionYBias) : 0)
            let section = Int(plane.location & sectionMask) - sectionBias
            for v in 0..<ChunkLayout.side {
                while rows[v] != 0 {
                    let u = rows[v].trailingZeroBitCount
                    let width = (~(rows[v] >> u)).trailingZeroBitCount
                    let mask = UInt16((UInt32(1) << width) - 1) << u
                    var height = 1
                    while v + height < ChunkLayout.side && rows[v + height] & mask == mask { height += 1 }
                    for row in v..<(v + height) { rows[row] &= ~mask }
                    let x = face < 2 ? normal : u
                    let y = face < 2 || face > 3 ? section * ChunkLayout.side + v : normal
                    let z = face < 2 ? u : face < 4 ? v : normal
                    let position = RenderPackPosition(UInt32(x), Int32(y), UInt32(z))
                    let surfaceShape =
                        FluidSurface.flatHeight(plane.shape).map { RenderMergedFluidFlag | $0 << RenderMergedFluidHeightShift } ?? plane.shape
                        * RenderLegacyWaterFlag
                    let shape = width == 1 && height == 1 ? plane.shape : RenderPackMergedShape(UInt32(width), UInt32(height), surfaceShape)
                    output.append(
                        TerrainQuad(
                            position: position, surface: plane.surface, tint: plane.tint, shape: shape,
                            light: plane.surface & RenderTerrainSavedLight != 0 ? plane.light : nil))
                }
            }
        }
        groups = [:]
        guard output.count > 32768 else {
            try check()
            return output.sorted(by: { a, b in
                if a.position != b.position { return a.position < b.position }
                if a.surface != b.surface { return a.surface < b.surface }
                if a.shape != b.shape { return a.shape < b.shape }
                return a.tint < b.tint
            })
        }
        var counts = [Int](repeating: 0, count: Int(RenderPositionLocalMask) + 1)
        for index in output.indices {
            if index & 1023 == 0 { try check() }
            counts[Int(output[index].position >> RenderPositionZShift)] += 1
        }
        var total = 0
        for z in counts.indices {
            let count = counts[z]
            counts[z] = total
            total += count
        }
        let starts = counts
        let empty = TerrainQuad(position: 0, surface: 0, tint: 0, shape: 0)
        var ordered = [TerrainQuad](repeating: empty, count: output.count)
        try ordered.withUnsafeMutableBufferPointer { target in
            try counts.withUnsafeMutableBufferPointer { positions in
                for index in output.indices {
                    if index & 1023 == 0 { try check() }
                    let quad = output[index]
                    let z = Int(quad.position >> RenderPositionZShift)
                    target[positions[z]] = quad
                    positions[z] += 1
                }
            }
        }
        output = []
        for z in starts.indices where starts[z] < counts[z] {
            try check()
            let range = starts[z]..<counts[z]
            var slice = ordered[range]
            slice.sort(by: { a, b in
                if a.position != b.position { return a.position < b.position }
                if a.surface != b.surface { return a.surface < b.surface }
                if a.shape != b.shape { return a.shape < b.shape }
                return a.tint < b.tint
            })
            ordered.replaceSubrange(range, with: slice)
        }
        return ordered
    }

}
