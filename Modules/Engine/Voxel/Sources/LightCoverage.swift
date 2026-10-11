package enum LightCoverage {
    package static func measure(_ features: [Bool],air: [Bool],size: SIMD3<Int>,radius: Int,check: @Sendable () throws -> Void = {}) rethrows -> (lights: Int,covered: Int) {
        try check()
        let lights = try features.indices.filter { i in
            if i & 4095 == 0 { try check() }
            return features[i]
        }
        guard !lights.isEmpty,air.contains(true) else { return (lights.count,0) }
        var offsets: [SIMD3<Int>] = []
        for dy in -radius...radius { for dz in -radius...radius { for dx in -radius...radius where dx*dx+dy*dy+dz*dz <= radius*radius {
            offsets.append(SIMD3(dx,dy,dz))
        } } }
        if lights.count*offsets.count > features.count*3 {
            let distances = try VoxelMorphology.squaredDistances(to: features,size: size,check: check)
            let squaredRadius = Int64(radius*radius)
            let covered = air.indices.reduce(0) { $0+(air[$1] && distances[$1] <= squaredRadius ? 1 : 0) }
            return (lights.count,covered)
        }
        let plane = size.x*size.z
        var covered = [Bool](repeating: false,count: air.count),count = 0
        for light in lights {
            try check()
            let point = SIMD3(light%size.x,light/plane,light/size.x%size.z)
            for offset in offsets {
                let p = point &+ offset
                guard p.x >= 0,p.y >= 0,p.z >= 0,p.x < size.x,p.y < size.y,p.z < size.z else { continue }
                let index = p.x+p.z*size.x+p.y*plane
                if air[index],!covered[index] { covered[index] = true; count += 1 }
            }
        }
        return (lights.count,count)
    }
}
