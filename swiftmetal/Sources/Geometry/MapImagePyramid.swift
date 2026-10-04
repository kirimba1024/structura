import Foundation

enum MapImagePyramid {
    static func levels(_ frame: MapFrame,check: @Sendable () throws -> Void = {}) throws -> [MapFrame] {
        var result: [MapFrame] = [],current = frame
        while max(current.imageWidth,current.imageHeight) > 64,result.count < 5 {
            try check()
            guard let next = try reduced(current,check: check) else { break }
            result.append(next)
            current = next
        }
        return result
    }

    static func reduced(_ frame: MapFrame,check: @Sendable () throws -> Void = {}) throws -> MapFrame? {
        guard var geometry = frame.geometry,frame.imageWidth > 1 || frame.imageHeight > 1 else { return nil }
        var result = frame
        let width: Int,height: Int
        if frame.pixelScale > 1 {
            guard frame.pixelScale.isMultiple(of: 2) else { return nil }
            result.pixelScale /= 2
            width = result.imageWidth; height = result.imageHeight
        } else {
            geometry.step *= 2
            width = geometry.width; height = geometry.height
            result = MapFrame(origin: frame.origin,width: width,pixels: Data(),loaded: frame.loaded,total: frame.total,
                              revision: frame.revision,geometry: geometry,isComplete: frame.isComplete,isApproximate: true,
                              documentRevision: frame.documentRevision,dependencies: frame.dependencies)
            var depths = [Int32](repeating: -1,count: width*height)
            var known = Data(count: depths.count)
            for y in 0..<height {
                try check()
                for x in 0..<width {
                    var complete = true,nearest: Int32 = -1
                    for sy in y*2..<min(y*2+2,frame.height) {
                        for sx in x*2..<min(x*2+2,frame.width) {
                            let index = sx+sy*frame.width
                            if frame.known?[index] == 0 { complete = false }
                            if let depth = frame.depths?[index],depth >= 0 { nearest = nearest < 0 ? depth : min(nearest,depth) }
                        }
                    }
                    let index = x+y*width
                    known[index] = complete ? 255 : 0
                    depths[index] = nearest
                }
            }
            result.depths = depths
            result.known = known
            result.coverage = MapCoverage.rectangles(known,width: width,height: height)
        }
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        try frame.pixels.withUnsafeBytes { (source: UnsafeRawBufferPointer) in
            for y in 0..<height {
                try check()
                for x in 0..<width {
                    var channels = SIMD3<Int>.zero,alpha = 0,samples = 0
                    for sy in y*2..<min(y*2+2,frame.imageHeight) {
                        for sx in x*2..<min(x*2+2,frame.imageWidth) {
                            let offset = (sx+sy*frame.imageWidth)*4,a = Int(source[offset+3])
                            channels &+= SIMD3(Int(source[offset]),Int(source[offset+1]),Int(source[offset+2])) &* a
                            alpha += a; samples += 1
                        }
                    }
                    guard alpha > 0 else { continue }
                    let offset = (x+y*width)*4
                    for channel in 0..<3 { pixels[offset+channel] = UInt8(channels[channel]/alpha) }
                    pixels[offset+3] = UInt8(alpha/max(1,samples))
                }
            }
        }
        result.pixels = Data(pixels)
        result.entities = []
        result.icons = [:]
        try check()
        return result
    }
}
