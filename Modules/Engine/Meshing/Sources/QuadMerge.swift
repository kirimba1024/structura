import Voxel
import WorldModel
import Foundation

package enum QuadMerge {
    private struct Plane: Hashable {
        let surface: UInt32
        let tint: UInt32
        let shape: UInt32
        let light: UInt32
        let location: UInt32
    }

    package static func merge(_ input: [TerrainQuad]) -> [TerrainQuad] { merge(input,check: {}) }

    package static func merge(_ input: [TerrainQuad],check: @Sendable () throws -> Void) rethrows -> [TerrainQuad] {
        try check()
        guard !input.isEmpty else { return [] }
        var groups: [Plane: SIMD16<UInt16>] = [:], output: [TerrainQuad] = []
        for (index,q) in input.enumerated() {
            if index & 1023 == 0 { try check() }
            let face = Int((q.surface >> 16) & 7)
            let flatFluid = (face == 2 || face == 3) && FluidSurface.flatHeight(q.shape) != nil
            guard face < 6, AmbientOcclusion.uniform(q.surface),q.savedLight == nil || TerrainLighting.uniform(q.light), q.shape == 0 || (q.shape == 1 && (face == 2 || face == 3)) || flatFluid else { output.append(q); continue }
            let x = Int(q.position & 255), z = Int(q.position >> 24), ly = Int(q.position >> 8 & 15)
            let u = face < 2 ? z : x, v = face < 2 || face > 3 ? ly : z
            let normal = face < 2 ? q.position & 255 : face < 4 ? q.position >> 8 & 65535 : q.position >> 24
            let key = Plane(surface: q.surface,tint: q.tint,shape: q.shape,light: q.light,location: normal << 12 | (q.position >> 12 & 4095))
            groups[key,default: .zero][v] |= UInt16(1) << u
        }
        for (index,entry) in groups.enumerated() {
            if index & 63 == 0 { try check() }
            let (plane,occupied) = entry
            var rows = occupied
            let face = Int(plane.surface >> 16 & 7)
            let normal = Int(plane.location >> 12)-(face == 2 || face == 3 ? 2048 : 0)
            let section = Int(plane.location & 4095)-128
            for v in 0..<16 {
                while rows[v] != 0 {
                    let u = rows[v].trailingZeroBitCount
                    let width = (~(rows[v] >> u)).trailingZeroBitCount
                    let mask = UInt16((UInt32(1) << width)-1) << u
                    var height = 1
                    while v+height < 16 && rows[v+height] & mask == mask { height += 1 }
                    for row in v..<(v+height) { rows[row] &= ~mask }
                    let x = face < 2 ? normal : u
                    let y = face < 2 || face > 3 ? section*16+v : normal
                    let z = face < 2 ? u : face < 4 ? v : normal
                    let position = UInt32(x) | UInt32(y+2048)<<8 | UInt32(z)<<24
                    let surfaceShape = FluidSurface.flatHeight(plane.shape).map { 1<<16 | $0<<9 } ?? plane.shape<<8
                    let shape = width == 1 && height == 1 ? plane.shape : 0x80000000 | UInt32(width-1) | UInt32(height-1)<<4 | surfaceShape
                    output.append(TerrainQuad(position: position,surface: plane.surface,tint: plane.tint,shape: shape,light: plane.surface & 0x80000000 != 0 ? plane.light : nil))
                }
            }
        }
        groups = [:]
        guard output.count > 32768 else { try check(); return output.sorted(by: { a,b in
                if a.position != b.position { return a.position < b.position }
                if a.surface != b.surface { return a.surface < b.surface }
                if a.shape != b.shape { return a.shape < b.shape }
                return a.tint < b.tint
            }) }
        var counts = [Int](repeating: 0,count: 256)
        for index in output.indices {
            if index & 1023 == 0 { try check() }
            counts[Int(output[index].position >> 24)] += 1
        }
        var total = 0
        for z in counts.indices { let count = counts[z]; counts[z] = total; total += count }
        let starts = counts
        let empty = TerrainQuad(position: 0,surface: 0,tint: 0,shape: 0)
        var ordered = [TerrainQuad](repeating: empty,count: output.count)
        try ordered.withUnsafeMutableBufferPointer { target in
            try counts.withUnsafeMutableBufferPointer { positions in
                for index in output.indices {
                    if index & 1023 == 0 { try check() }
                    let quad = output[index], z = Int(quad.position >> 24)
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
            slice.sort(by: { a,b in
                if a.position != b.position { return a.position < b.position }
                if a.surface != b.surface { return a.surface < b.surface }
                if a.shape != b.shape { return a.shape < b.shape }
                return a.tint < b.tint
            })
            ordered.replaceSubrange(range,with: slice)
        }
        return ordered
    }

}
