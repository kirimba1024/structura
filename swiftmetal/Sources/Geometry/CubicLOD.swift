import Foundation

enum CubicLOD {
    static func reduce(_ pages: [Int: [UInt32]],step: Int,blocks: [RenderBlock],coarse: [UInt32: UInt32]) -> [Int: [UInt32]] {
        guard step > 1 else { return pages }
        var result = pages
        for (sy,original) in pages {
            var cells = original, counts = [Int](repeating: 0,count: blocks.count)
            var touched: [UInt32] = []; touched.reserveCapacity(64)
            for y in stride(from: 0,to: 16,by: step) { for z in stride(from: 0,to: 16,by: step) { for x in stride(from: 0,to: 16,by: step) {
                touched.removeAll(keepingCapacity: true)
                var transparent = false
                for dy in 0..<step { for dz in 0..<step { for dx in 0..<step {
                    let id = original[x+dx+(z+dz)*16+(y+dy)*256], block = blocks[Int(id)]
                    transparent = transparent || block.kind == 2 || (!block.isAir && block.kind != 3 && coarse[id] == nil)
                    if !block.isAir && block.kind != 3 {
                        if counts[Int(id)] == 0 { touched.append(id) }
                        counts[Int(id)] += 1
                    }
                } } }
                let representative = touched.max { a,b in
                    let pa = blocks[Int(a)].kind == 0, pb = blocks[Int(b)].kind == 0
                    if pa != pb { return !pa }
                    let ca = counts[Int(a)], cb = counts[Int(b)]
                    return ca == cb ? a < b : ca < cb
                }
                for id in touched { counts[Int(id)] = 0 }
                if transparent { continue }
                let value = representative.flatMap { coarse[$0] } ?? 0
                for dy in 0..<step { for dz in 0..<step { for dx in 0..<step {
                    let px = x+dx, pz = z+dz
                    if px > 0 && px < 15 && pz > 0 && pz < 15 { cells[px+pz*16+(y+dy)*256] = value }
                } } }
            } } }
            result[sy] = cells
        }
        return result
    }
}

enum QuadMerge {
    private struct Plane: Hashable {
        let surface: UInt32
        let tint: UInt32
        let shape: UInt32
        let normal: Int
        let section: Int
    }

    static func merge(_ input: [TerrainQuad]) -> [TerrainQuad] {
        var groups: [Plane: SIMD16<UInt16>] = [:], output: [TerrainQuad] = []
        for q in input {
            let face = Int((q.surface >> 16) & 7)
            let flatFluid = (face == 2 || face == 3) && FluidSurface.flatHeight(q.shape) != nil
            guard face < 6, AmbientOcclusion.uniform(q.surface), q.shape == 0 || (q.shape == 1 && (face == 2 || face == 3)) || flatFluid else { output.append(q); continue }
            let x = Int(q.position & 255), y = Int((q.position >> 8) & 65535)-2048, z = Int(q.position >> 24)
            let sy = floorDiv(y,16), ly = y-sy*16
            let u = face < 2 ? z : x, v = face < 2 || face > 3 ? ly : z
            let normal = face < 2 ? x : face < 4 ? y : z
            let key = Plane(surface: q.surface,tint: q.tint,shape: q.shape,normal: normal,section: sy)
            groups[key,default: .zero][v] |= UInt16(1) << u
        }
        for (plane,occupied) in groups {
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
                    output.append(TerrainQuad(position: position,surface: plane.surface,tint: plane.tint,shape: shape))
                }
            }
        }
        return output.sorted { a,b in
            if a.position != b.position { return a.position < b.position }
            if a.surface != b.surface { return a.surface < b.surface }
            if a.shape != b.shape { return a.shape < b.shape }
            return a.tint < b.tint
        }
    }
}
