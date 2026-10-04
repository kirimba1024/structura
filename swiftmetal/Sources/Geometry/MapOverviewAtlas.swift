import Foundation
import Synchronization

final class MapOverviewAtlas: Sendable {
    private struct Layer {
        let geometry: MapGeometry
        let coverage: [Bool]
        let fallback: MapFrame?
        var colors: [SIMD4<UInt64>]
        var known: [UInt64]
        var approximate: Bool
        var depths: [Int64]
    }
    private let layer: Mutex<Layer>

    init(points: [ColumnAddress],height: WorldHeight,fallback: [MapFrame] = [],geometry: MapGeometry? = nil) {
        let lowX = points.map(\.x).min()!*16,lowZ = points.map(\.z).min()!*16
        let highX = points.map(\.x).max()!*16+15,highZ = points.map(\.z).max()!*16+15
        let bounds = BlockSelection(BlockPosition(x: lowX,y: height.minimum,z: lowZ),BlockPosition(x: highX,y: height.maximum-1,z: highZ))
        var step = 1
        while (max(bounds.dimensions.x,bounds.dimensions.z)+step-1)/step > 1024 { step *= 2 }
        let g = geometry ?? MapGeometry(bounds: bounds,projection: .top,mode: .surface,plane: 0,step: step)
        var coverage = [Bool](repeating: false,count: g.width*g.height)
        for point in points {
            let a = g.coordinate(BlockPosition(x: point.x*16,y: height.minimum,z: point.z*16))
            let b = g.coordinate(BlockPosition(x: point.x*16+15,y: height.minimum,z: point.z*16+15))
            let x0 = max(0,a.x),x1 = min(g.width-1,b.x),y0 = max(0,a.y),y1 = min(g.height-1,b.y)
            if x0 <= x1,y0 <= y1 { for y in y0...y1 { for x in x0...x1 { coverage[x+y*g.width] = true } } }
        }
        layer = Mutex(Layer(geometry: g,coverage: coverage,fallback: fallback.first { $0.geometry == g },
            colors: Array(repeating: .zero,count: g.width*g.height),known: Array(repeating: 0,count: g.width*g.height),approximate: g.step > 1,depths: Array(repeating: 0,count: g.width*g.height)))
    }

    func install(_ column: MapOverviewColumn,sample: MapOverviewSample) {
        guard let surface = column.surface,let heights = column.heights,surface.count == 256,heights.count == 256 else { return }
        layer.withLock { layer in
            let g = layer.geometry
            layer.approximate = layer.approximate || sample.size > 1
            for z in 0..<16 { for x in 0..<16 {
                let color = surface[x+z*16],height = heights[x+z*16]
                let lowX = sample.lower.x*16+x*sample.size,lowZ = sample.lower.z*16+z*sample.size
                let highX = lowX+sample.size,highZ = lowZ+sample.size
                let x0 = max(0,floorDiv(lowX-g.low.x,g.step)),x1 = min(g.width-1,floorDiv(highX-1-g.low.x,g.step))
                let y0 = max(0,floorDiv(lowZ-g.low.z,g.step)),y1 = min(g.height-1,floorDiv(highZ-1-g.low.z,g.step))
                guard x0 <= x1,y0 <= y1 else { continue }
                for y in y0...y1 { for px in x0...x1 {
                    let index = px+y*g.width
                    guard layer.coverage[index] else { continue }
                    let width = min(highX,g.low.x+(px+1)*g.step)-max(lowX,g.low.x+px*g.step)
                    let depth = min(highZ,g.low.z+(y+1)*g.step)-max(lowZ,g.low.z+y*g.step)
                    let weight = UInt64(width*depth)
                    layer.known[index] += weight
                    guard color >> 24 > 0,height >= g.low.y,height <= g.high.y else { continue }
                    layer.colors[index] &+= SIMD4(UInt64(color & 255)*weight,UInt64(color >> 8 & 255)*weight,UInt64(color >> 16 & 255)*weight,weight)
                    layer.depths[index] += Int64(g.high.y-Int(height))*Int64(weight)
                } }
            } }
        }
    }

    func frames(loaded: Int,total: Int) -> [MapFrame] {
        layer.withLock { layer in
            let g = layer.geometry
            var pixels = layer.fallback?.pixels.withUnsafeBytes { Array($0.bindMemory(to: UInt32.self)) } ?? Array(repeating: 0,count: g.width*g.height)
            var depths = layer.fallback?.depths ?? Array(repeating: Int32(-1),count: pixels.count)
            for index in pixels.indices {
                let color = layer.colors[index],weight = color.w
                guard layer.known[index] > 0 else { continue }
                guard weight > 0 else { pixels[index] = 0; depths[index] = -1; continue }
                pixels[index] = UInt32(color.x/weight) | UInt32(color.y/weight)<<8 | UInt32(color.z/weight)<<16 | 0xff000000
                depths[index] = Int32(layer.depths[index]/Int64(weight))
            }
            let known = Data(layer.known.enumerated().map { index,weight in
                let x = index%g.width,y = index/g.width
                let area = min(g.step,g.high.x-g.low.x+1-x*g.step)*min(g.step,g.high.z-g.low.z+1-y*g.step)
                return !layer.coverage[index] || weight >= UInt64(area) ? UInt8(255) : 0
            })
            return [MapFrame(origin: g.bounds.lower.column,width: g.width,pixels: pixels.withUnsafeBytes { Data($0) },
                loaded: loaded,total: total,geometry: g,depths: depths,isApproximate: layer.approximate,known: known,coverage: MapCoverage.rectangles(known,width: g.width,height: g.height))]
        }
    }
}
