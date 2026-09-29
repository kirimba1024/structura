import Foundation

struct MapTile: Sendable {
    let pixels: [UInt8]
    let heights: [Int16]
}

enum MapRaster {
    static func color(_ state: BlockState,materials: MaterialLibrary,face: Int = 3) -> SIMD4<UInt8> {
        let material = materials.material(state),layer = Int(material.faces[face])
        guard layer < materials.textures.count else { return SIMD4(255,0,255,255) }
        let rgba = materials.textures[layer].rgba
        var rgb = SIMD3<Double>.zero,count = 0.0
        for i in stride(from: 0,to: rgba.count,by: 4) where rgba[i+3] > 0 {
            rgb += SIMD3(Double(rgba[i]),Double(rgba[i+1]),Double(rgba[i+2])); count += 1
        }
        rgb /= max(1,count)
        let tint = state.name == "minecraft:grass_block" ? MaterialLibrary.grassTint : material.tint
        for channel in 0..<3 { rgb[channel] *= pow(Double((tint >> (channel*8)) & 255)/255,1/2.2) }
        return SIMD4(UInt8(clamping: Int(rgb.x)),UInt8(clamping: Int(rgb.y)),UInt8(clamping: Int(rgb.z)),255)
    }
    static func build(_ column: ChunkColumn,materials: MaterialLibrary,slice: Int?) -> MapTile {
        var colors: [BlockState: SIMD4<UInt8>] = [:]
        var pixels = [UInt8](repeating: 0,count: 1024), heights = [Int16](repeating: -2048,count: 256)
        let sections = column.sections.keys.sorted(by: >)
        func color(_ state: BlockState) -> SIMD4<UInt8> {
            if let ready = colors[state] { return ready }
            let value = Self.color(state,materials: materials)
            colors[state] = value; return value
        }
        for z in 0..<16 { for x in 0..<16 {
            let i = x+z*16
            outer: for sy in sections {
                if let slice,sy*16 > slice { continue }
                let page = column.sections[sy]!
                for y in stride(from: min(15,(slice ?? (sy*16+15))-sy*16),through: 0,by: -1) {
                    let state = page.state(x,y,z)
                    if state.isAir || state.isOmitted { continue }
                    let rgba = color(state)
                    pixels[i*4] = rgba.x; pixels[i*4+1] = rgba.y; pixels[i*4+2] = rgba.z; pixels[i*4+3] = 255
                    heights[i] = Int16(sy*16+y); break outer
                }
            }
        } }
        return MapTile(pixels: pixels,heights: heights)
    }
}
