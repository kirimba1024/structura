import Voxel
import Meshing
import Foundation

package enum ProjectionPacking {
    package struct Tile {
        package let index: Int
        package let origin: SIMD2<Double>
        package let size: SIMD2<Double>
        package let scale: Double
        package init(index: Int, origin: SIMD2<Double>, size: SIMD2<Double>, scale: Double) {
            self.index = index
            self.origin = origin
            self.size = size
            self.scale = scale
        }
    }

    package static func fit(_ dimensions: [SIMD2<Int>],in size: SIMD2<Double>) -> [Tile] {
        guard dimensions.count == 6,size.x > 0,size.y > 0 else { return [] }
        let gap = 4.0,label = 20.0
        var best: [[Int]] = [],bestScale = 0.0
        func evaluate(_ rows: [[Int]]) {
            let height = rows.reduce(0.0) { $0+Double($1.map { dimensions[$0].y }.max()!) }
            var scale = max(0,(size.y-Double(rows.count)*label-Double(rows.count-1)*gap)/height)
            for row in rows {
                let width = row.reduce(0) { $0+dimensions[$1].x }
                scale = min(scale,(size.x-Double(row.count-1)*gap)/Double(width))
            }
            guard scale > bestScale else { return }
            if rows.allSatisfy({ row in row.reduce(0.0) { $0+max(48,Double(dimensions[$1].x)*scale) }+Double(row.count-1)*gap <= size.x }) {
                best = rows; bestScale = scale
            } else {
                var lower = 0.0,upper = scale
                for _ in 0..<20 {
                    let middle = (lower+upper)/2
                    let fits = rows.allSatisfy { row in row.reduce(0.0) { $0+max(48,Double(dimensions[$1].x)*middle) }+Double(row.count-1)*gap <= size.x }
                    if fits { lower = middle } else { upper = middle }
                }
                if lower > bestScale { best = rows; bestScale = lower }
            }
        }
        func arrange(_ index: Int,rows: [[Int]]) {
            if index == dimensions.count { evaluate(rows); return }
            for row in rows.indices {
                var next = rows; next[row].append(index)
                arrange(index+1,rows: next)
            }
            if rows.count < 3 { arrange(index+1,rows: rows+[[index]]) }
        }
        arrange(0,rows: [])
        var result: [Tile] = [],y = 0.0
        for row in best {
            let height = Double(row.map { dimensions[$0].y }.max()!)*bestScale
            var x = 0.0
            for index in row {
                let extent = SIMD2(Double(dimensions[index].x),Double(dimensions[index].y))*bestScale
                let width = max(48,extent.x)
                result.append(Tile(index: index,origin: SIMD2(x,y),size: SIMD2(width,height+label),scale: bestScale))
                x += width+gap
            }
            y += height+label+gap
        }
        return result
    }
}
