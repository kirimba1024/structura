import Foundation
import Meshing
import RenderStyle
import Voxel
import WorldModel

package struct GuideLines: Equatable, Sendable {
    package static let reach = 8
    package static let rows = 3
    package let chunks: Bool
    package let sections: Bool
    package let height: ClosedRange<Int>
    package let buildPlane: BlockSelection?
    package let planeY: Int?
    package let structureBounds: BlockSelection?
    package let expansion: BlockSelection?
    package let resize: BlockSelection?

    package func vertices(camera: SIMD3<Double>) -> [SIMD4<Float>] {
        guard chunks || sections || buildPlane != nil || structureBounds != nil else { return [] }
        let cx = Int(floor(camera.x / 16))
        let cz = Int(floor(camera.z / 16))
        let reach = Self.reach
        func point(_ x: Int, _ y: Int, _ z: Int, _ kind: Float) -> SIMD4<Float> {
            SIMD4(Float(Double(x) - camera.x), Float(Double(y) - camera.y), Float(Double(z) - camera.z), kind)
        }
        var result: [SIMD4<Float>] = []
        func box(_ bounds: BlockSelection, kind: Float, excluding current: BlockSelection? = nil) {
            let lower = SIMD3(bounds.lower.x, bounds.lower.y, bounds.lower.z)
            let upper = SIMD3(bounds.upper.x + 1, bounds.upper.y + 1, bounds.upper.z + 1)
            let oldLower = current.map { SIMD3($0.lower.x, $0.lower.y, $0.lower.z) }
            let oldUpper = current.map { SIMD3($0.upper.x + 1, $0.upper.y + 1, $0.upper.z + 1) }
            func edge(_ a: SIMD3<Int>, _ b: SIMD3<Int>) {
                guard a != b else { return }
                result += [point(a.x, a.y, a.z, kind), point(b.x, b.y, b.z, kind)]
            }
            for axis in 0..<3 {
                let u = (axis + 1) % 3
                let v = (axis + 2) % 3
                for corner in 0..<4 {
                    var a = lower
                    a[u] = corner & 1 == 0 ? lower[u] : upper[u]
                    a[v] = corner & 2 == 0 ? lower[v] : upper[v]
                    var b = a
                    b[axis] = upper[axis]
                    if let oldLower, let oldUpper,
                        a[u] == oldLower[u] || a[u] == oldUpper[u], a[v] == oldLower[v] || a[v] == oldUpper[v]
                    {
                        var low = a
                        low[axis] = oldLower[axis]
                        edge(a, low)
                        var high = b
                        high[axis] = oldUpper[axis]
                        edge(high, b)
                    } else {
                        edge(a, b)
                    }
                }
            }
        }
        if let structureBounds {
            box(structureBounds, kind: RenderGuideStructure)
            if let resize { box(resize, kind: RenderGuideExpansion) }
            if let expansion, structureBounds.union(expansion) != structureBounds {
                box(structureBounds.union(expansion), kind: RenderGuideExpansion, excluding: structureBounds)
            }
        }
        if let bounds = buildPlane, bounds.lower.x <= 0, bounds.upper.x >= 0, bounds.lower.z <= 0, bounds.upper.z >= 0 {
            let y = planeY ?? bounds.lower.y
            result += [point(0, y, 0, RenderGuideAxisY), point(0, y + min(8, bounds.dimensions.y), 0, RenderGuideAxisY)]
        }
        guard chunks || sections else { return result }
        let low = height.lowerBound
        let high = height.upperBound + 1
        for i in -reach...(reach + 1) {
            for j in -reach...(reach + 1) {
                let x = (cx + i) * 16
                let z = (cz + j) * 16
                result += [point(x, low, z, RenderGuideChunk), point(x, high, z, RenderGuideChunk)]
            }
        }
        guard sections else { return result }
        let cy = Int(floor(camera.y / 16))
        for level in (cy - Self.rows)...(cy + Self.rows + 1) where level * 16 >= low && level * 16 <= high {
            let y = level * 16
            for i in -reach...(reach + 1) {
                result += [point((cx + i) * 16, y, (cz - reach) * 16, RenderGuideSection), point((cx + i) * 16, y, (cz + reach + 1) * 16, RenderGuideSection)]
                result += [point((cx - reach) * 16, y, (cz + i) * 16, RenderGuideSection), point((cx + reach + 1) * 16, y, (cz + i) * 16, RenderGuideSection)]
            }
        }
        return result
    }
    package init(
        chunks: Bool, sections: Bool, height: ClosedRange<Int>, buildPlane: BlockSelection? = nil, planeY: Int? = nil,
        structureBounds: BlockSelection? = nil, expansion: BlockSelection? = nil, resize: BlockSelection? = nil
    ) {
        self.chunks = chunks
        self.sections = sections
        self.height = height
        self.buildPlane = buildPlane
        self.planeY = planeY
        self.structureBounds = structureBounds
        self.expansion = expansion
        self.resize = resize
    }
}
