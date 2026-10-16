import Voxel
import WorldModel
import Foundation

package enum QuadMerge {
    private struct Plane: Hashable {
        let surface: UInt32
        let tint: UInt32
        let shape: UInt32
        let light: UInt32?
        let normal: Int
        let section: Int
    }

    package static func merge(_ input: [TerrainQuad]) -> [TerrainQuad] { merge(input,check: {}) }

    package static func merge(_ input: [TerrainQuad],check: @Sendable () throws -> Void) rethrows -> [TerrainQuad] {
        try check()
        var groups: [Plane: SIMD16<UInt16>] = [:], slices = [[TerrainQuad]](repeating: [],count: 256)
        for (index,q) in input.enumerated() {
            if index & 1023 == 0 { try check() }
            let face = Int((q.surface >> 16) & 7)
            let flatFluid = (face == 2 || face == 3) && FluidSurface.flatHeight(q.shape) != nil
            guard face < 6, AmbientOcclusion.uniform(q.surface),q.savedLight == nil || TerrainLighting.uniform(q.light), q.shape == 0 || (q.shape == 1 && (face == 2 || face == 3)) || flatFluid else { slices[Int(q.position >> 24)].append(q); continue }
            let x = Int(q.position & 255), y = Int((q.position >> 8) & 65535)-2048, z = Int(q.position >> 24)
            let sy = floorDiv(y,16), ly = y-sy*16
            let u = face < 2 ? z : x, v = face < 2 || face > 3 ? ly : z
            let normal = face < 2 ? x : face < 4 ? y : z
            let key = Plane(surface: q.surface,tint: q.tint,shape: q.shape,light: q.savedLight,normal: normal,section: sy)
            groups[key,default: .zero][v] |= UInt16(1) << u
        }
        for (index,entry) in groups.enumerated() {
            if index & 63 == 0 { try check() }
            let (plane,occupied) = entry
            var rows = occupied
            let face = Int(plane.surface >> 16 & 7)
            for v in 0..<16 {
                while rows[v] != 0 {
                    let u = rows[v].trailingZeroBitCount
                    let width = (~(rows[v] >> u)).trailingZeroBitCount
                    let mask = UInt16((UInt32(1) << width)-1) << u
                    var height = 1
                    while v+height < 16 && rows[v+height] & mask == mask { height += 1 }
                    for row in v..<(v+height) { rows[row] &= ~mask }
                    let x = face < 2 ? plane.normal : u
                    let y = face < 2 || face > 3 ? plane.section*16+v : plane.normal
                    let z = face < 2 ? u : face < 4 ? v : plane.normal
                    let position = UInt32(x) | UInt32(y+2048)<<8 | UInt32(z)<<24
                    let surfaceShape = FluidSurface.flatHeight(plane.shape).map { 1<<16 | $0<<9 } ?? plane.shape<<8
                    let shape = width == 1 && height == 1 ? plane.shape : 0x80000000 | UInt32(width-1) | UInt32(height-1)<<4 | surfaceShape
                    slices[z].append(TerrainQuad(position: position,surface: plane.surface,tint: plane.tint,shape: shape,light: plane.light))
                }
            }
        }
        var output: [TerrainQuad] = []
        output.reserveCapacity(slices.reduce(0) { $0+$1.count })
        for index in slices.indices where !slices[index].isEmpty {
            try check()
            slices[index].sort { a,b in
                if a.position != b.position { return a.position < b.position }
                if a.surface != b.surface { return a.surface < b.surface }
                if a.shape != b.shape { return a.shape < b.shape }
                return a.tint < b.tint
            }
            output.append(contentsOf: slices[index])
            slices[index] = []
        }
        return output
    }
}
