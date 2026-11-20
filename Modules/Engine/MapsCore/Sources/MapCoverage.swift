import Foundation

package struct MapPixelRect: Hashable, Sendable {
    package let x: Int
    package let y: Int
    package let width: Int
    package var height: Int
    package init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

package enum MapCoverage {
    package static func rectangles(_ known: Data?, width: Int, height: Int) -> [MapPixelRect] {
        guard let known, width > 0, height > 0, width <= Int.max / height, known.count == width * height else { return [] }
        var result: [MapPixelRect] = []
        var previous: [SIMD2<Int>: Int] = [:]
        for y in 0..<height {
            var current: [SIMD2<Int>: Int] = [:]
            var x = 0
            while x < width {
                guard known[x + y * width] != 0 else {
                    x += 1
                    continue
                }
                let start = x
                while x < width, known[x + y * width] != 0 { x += 1 }
                let run = SIMD2(start, x - start)
                if let index = previous[run] {
                    result[index].height += 1
                    current[run] = index
                } else {
                    current[run] = result.count
                    result.append(MapPixelRect(x: start, y: y, width: x - start, height: 1))
                }
            }
            previous = current
        }
        return result
    }
}
