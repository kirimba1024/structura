import Foundation

enum MapObjectDensity {
    static func pixels(_ frame: MapFrame,itemsOnly: Bool,check: @Sendable () throws -> Void) throws -> Data {
        guard let geometry = frame.geometry,frame.hasEntityMarkers else { return frame.pixels }
        var counts: [SIMD2<Int>: Int] = [:]
        let horizontal = geometry.projection.horizontalAxis,vertical = geometry.projection.verticalAxis
        for entity in frame.entities {
            if itemsOnly,entity.entity?.id != "minecraft:item" { continue }
            let point = SIMD3(entity.position.x,entity.position.y,entity.position.z)
            counts[SIMD2(floorDiv(point[horizontal],16),floorDiv(point[vertical],16)),default: 0] += 1
        }
        var result = Data(count: frame.pixels.count)
        for y in 0..<geometry.height {
            try check()
            for x in 0..<geometry.width {
                let index = x+y*geometry.width
                guard (frame.known?[index] ?? 255) != 0 else { continue }
                let point = geometry.position(x: x,y: y,depth: 0)
                let values = SIMD3(point.x,point.y,point.z)
                let count = counts[SIMD2(floorDiv(values[horizontal],16),floorDiv(values[vertical],16)),default: 0]
                let color = color(count)
                for py in 0..<frame.pixelScale { for px in 0..<frame.pixelScale {
                    let offset = x*frame.pixelScale+px+(y*frame.pixelScale+py)*frame.imageWidth
                    result[offset*4] = color.x; result[offset*4+1] = color.y; result[offset*4+2] = color.z; result[offset*4+3] = 255
                } }
            }
        }
        return result
    }

    static func color(_ count: Int) -> SIMD3<UInt8> {
        switch count {
        case ...0: SIMD3(31,45,65)
        case 1...3: SIMD3(56,142,146)
        case 4...15: SIMD3(230,202,91)
        case 16...63: SIMD3(221,123,58)
        default: SIMD3(187,56,67)
        }
    }
}
