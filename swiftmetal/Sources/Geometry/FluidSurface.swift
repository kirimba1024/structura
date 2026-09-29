import Foundation

enum FluidSurface {
    static let flag: UInt32 = 0x40000000
    static func kind(_ state: BlockState) -> Int {
        if state.name == "minecraft:lava" { return 2 }
        if state.properties["waterlogged"] == "true" || ["minecraft:water","minecraft:bubble_column","minecraft:seagrass","minecraft:tall_seagrass","minecraft:kelp","minecraft:kelp_plant"].contains(state.name) { return 1 }
        return 0
    }

    static func levelHeight(_ state: BlockState) -> Float {
        let level = Int(state.properties["level"] ?? "0") ?? 0
        return Float(8-(level >= 8 ? 0 : min(7,max(0,level))))/9
    }
    static func flatHeight(_ shape: UInt32) -> UInt32? {
        guard shape & 0xc0000000 == flag else { return nil }
        let first = shape & 127
        return (1..<4).allSatisfy({ shape >> ($0*7) & 127 == first }) ? first : nil
    }
    static func shape(at center: Int,kind: Int,halo: [UInt32],kinds: [Int],heights: [Float],solid: [Bool]) -> UInt32 {
        func height(_ index: Int) -> Float {
            let id = Int(halo[index])
            if kinds[id] != kind { return solid[id] ? -1 : 0 }
            if kinds[Int(halo[index+324])] == kind { return 1 }
            return heights[id]
        }
        let own = height(center)
        var packed = flag
        for corner in 0..<4 {
            let dx = corner & 1 == 0 ? -1 : 1,dz = corner & 2 == 0 ? -18 : 18
            let a = height(center+dx),b = height(center+dz)
            let values = SIMD4(own,a,b,a > 0 || b > 0 ? height(center+dx+dz) : -1)
            var sum: Float = 0,weight: Float = 0
            var full = false
            for i in 0..<4 where values[i] >= 0 {
                let value = values[i]; full = full || value == 1
                let w: Float = value >= 0.8 ? 10 : 1
                sum += value*w; weight += w
            }
            let value: Float = full ? 1 : weight > 0 ? sum/weight : 0
            packed |= UInt32((value*127).rounded()) << (corner*7)
        }
        return packed
    }

    static func height(_ shape: UInt32,x: Float,z: Float) -> Float {
        let corner = (x > 0.5 ? 1 : 0)+(z > 0.5 ? 2 : 0)
        return Float(shape >> (corner*7) & 127)/127
    }
}
