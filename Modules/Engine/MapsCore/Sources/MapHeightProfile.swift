import Foundation
import WorldModel

package struct MapHeightProfile: Sendable {
    package let columns: [WorldHeight?]

    package init(_ map: ProjectedMap, geometry: MapGeometry) {
        var columns = [WorldHeight?](repeating: nil, count: geometry.width)
        for x in 0..<geometry.width {
            var minimum: Int?
            var maximum: Int?
            for y in 0..<geometry.height where map.depths[x + y * geometry.width] >= 0 {
                let height = geometry.position(x: x, y: y, depth: 0).y
                minimum = min(minimum ?? height, height)
                maximum = max(maximum ?? height, height)
            }
            if let minimum, let maximum { columns[x] = WorldHeight(minimum: minimum, height: maximum - minimum + 1) }
        }
        self.columns = columns
    }

    package func height(around position: SIMD3<Double>, span: Double, region: MapViewRegion) -> WorldHeight? {
        let center = region.coordinates(position).x
        let count = Double(columns.count)
        let half = span / region.span / 2
        let lower = max(0, Int(floor((center - half) * count)))
        let upper = min(columns.count - 1, Int(ceil((center + half) * count)) - 1)
        guard lower <= upper else { return nil }
        var minimum: Int?
        var maximum: Int?
        for height in columns[lower...upper].compactMap({ $0 }) {
            minimum = min(minimum ?? height.minimum, height.minimum)
            maximum = max(maximum ?? height.maximum, height.maximum)
        }
        guard let minimum, let maximum else { return nil }
        return WorldHeight(minimum: minimum, height: maximum - minimum)
    }
}
