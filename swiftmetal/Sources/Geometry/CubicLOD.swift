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
                    transparent = transparent || block.kind == 2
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
        var groups: [Plane: [Int: TerrainQuad]] = [:], output: [TerrainQuad] = []
        for q in input {
            let face = Int((q.surface >> 16) & 7)
            guard face < 6, q.shape == 0 || (q.shape == 1 && (face == 2 || face == 3)) else { output.append(q); continue }
            let x = Int(q.position & 255), y = Int((q.position >> 8) & 65535)-2048, z = Int(q.position >> 24)
            let sy = floorDiv(y,16), ly = y-sy*16
            let u = face < 2 ? z : x, v = face < 2 || face > 3 ? ly : z
            let normal = face < 2 ? x : face < 4 ? y : z
            let key = Plane(surface: q.surface,tint: q.tint,shape: q.shape,normal: normal,section: sy)
            groups[key,default: [:]][u+v*16] = q
        }
        for (_,plane) in groups {
            var grid = plane
            for index in plane.keys.sorted() {
                let u = index & 15, v = index >> 4
                guard let q = grid[u+v*16] else { continue }
                var width = 1, height = 1
                while u+width < 16 && grid[u+width+v*16] != nil { width += 1 }
                while v+height < 16 && (0..<width).allSatisfy({ grid[u+$0+(v+height)*16] != nil }) { height += 1 }
                for dy in 0..<height { for dx in 0..<width { grid[u+dx+(v+dy)*16] = nil } }
                let shape = width == 1 && height == 1 ? q.shape : 0x80000000 | UInt32(width-1) | UInt32(height-1)<<4 | q.shape<<8
                output.append(TerrainQuad(position: q.position,surface: q.surface,tint: q.tint,shape: shape))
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
