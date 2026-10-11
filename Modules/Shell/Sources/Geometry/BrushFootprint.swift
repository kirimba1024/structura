import WorldModel
import Foundation

enum BrushShape: String,CaseIterable,Sendable { case sphere = "Sphere",box = "Box",cylinder = "Cylinder",disk = "Disk",square = "Square" }

struct BrushSettings: Equatable,Sendable {
    var radius: Int
    var shape: BrushShape
    var axis = BlockAxis.y
    var height = 1

    var offsets: [SIMD3<Int>] {
        let radius = min(16,max(0,radius)),height = min(33,max(1,height))
        var low = SIMD3(repeating: -radius),high = SIMD3(repeating: radius)
        if shape == .cylinder || shape == .disk || shape == .square {
            let height = shape == .cylinder ? height : 1
            low[axis.index] = -(height/2); high[axis.index] = low[axis.index]+height-1
        }
        var points: [SIMD3<Int>] = []
        for y in low.y...high.y { for z in low.z...high.z { for x in low.x...high.x {
            let p = SIMD3(x,y,z)
            let distance = shape == .sphere ? x*x+y*y+z*z : (0..<3).filter { $0 != axis.index }.reduce(0) { $0+p[$1]*p[$1] }
            if shape == .box || shape == .square || distance <= radius*radius { points.append(p) }
        } } }
        return points
    }
}

enum BrushFootprint {
    private struct Edge: Hashable { let a: SIMD3<Int>; let b: SIMD3<Int> }

    static func lines(_ settings: BrushSettings) -> [SIMD4<Float>] {
        let cells = Set(settings.offsets)
        var edges = Set<Edge>()
        for cell in cells { for axis in 0..<3 { for side in [0,1] {
            var neighbor = cell; neighbor[axis] += side == 0 ? -1 : 1
            guard !cells.contains(neighbor) else { continue }
            let axes = (0..<3).filter { $0 != axis }
            var corner = cell; corner[axis] += side
            for u in 0...1 { for v in 0...1 {
                var point = corner; point[axes[0]] += u; point[axes[1]] += v
                if u == 0 { var end = point; end[axes[0]] += 1; edges.insert(Edge(a: point,b: end)) }
                if v == 0 { var end = point; end[axes[1]] += 1; edges.insert(Edge(a: point,b: end)) }
            } }
        } } }
        return edges.flatMap { [SIMD4(Float($0.a.x),Float($0.a.y),Float($0.a.z),1),SIMD4(Float($0.b.x),Float($0.b.y),Float($0.b.z),1)] }
    }
}
