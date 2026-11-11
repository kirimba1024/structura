import XCTest
import simd

@testable import Assets

final class ModelGeometryMaskTests: XCTestCase {
    func testPackedRectangleCoverageMatchesIndependentCellRaster() {
        var seed: UInt64 = 42
        func next() -> Float {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1
            return Float((seed >> 32) % 2001) / 1000 * 1.2 - 0.1
        }
        for face in 0..<6 {
            for covering in [false, true] {
                for index in 0..<512 {
                    let a = SIMD2(next(), next())
                    let b = SIMD2(next(), next())
                    var lo = SIMD3<Float>.zero
                    var hi = SIMD3<Float>(repeating: 1)
                    let axis = face / 2
                    let u = axis == 0 ? 2 : 0
                    let v = axis == 1 ? 2 : 1
                    lo[u] = min(a.x, b.x)
                    hi[u] = max(a.x, b.x)
                    lo[v] = min(a.y, b.y)
                    hi[v] = max(a.y, b.y)
                    if index < 17 {
                        lo[u] = Float(index) / 16
                        hi[u] = 1
                        lo[v] = 0
                        hi[v] = Float(index) / 16
                    }
                    let points = ModelGeometry.points(face, lo: lo, hi: hi)
                    let result = ModelGeometry.mask(points, face: face, covering: covering)
                    var expected = FaceMask()
                    if points.allSatisfy({ abs($0[axis] - Float(face % 2)) < 0.0001 }), lo[u] * 16 >= -0.0001, hi[u] * 16 <= 16.0001, lo[v] * 16 >= -0.0001,
                        hi[v] * 16 <= 16.0001
                    {
                        for y in 0..<16 {
                            for x in 0..<16 {
                                let left = covering ? Float(x + 1) > lo[u] * 16 + 0.0001 : Float(x) >= lo[u] * 16 - 0.0001
                                let right = covering ? Float(x) < hi[u] * 16 - 0.0001 : Float(x + 1) <= hi[u] * 16 + 0.0001
                                let bottom = covering ? Float(y + 1) > lo[v] * 16 + 0.0001 : Float(y) >= lo[v] * 16 - 0.0001
                                let top = covering ? Float(y) < hi[v] * 16 - 0.0001 : Float(y + 1) <= hi[v] * 16 + 0.0001
                                if left && right && bottom && top {
                                    let bit = y * 16 + x
                                    expected.bits[bit / 64] |= UInt64(1) << (bit % 64)
                                }
                            }
                        }
                    }
                    XCTAssertEqual(result, expected, "face \(face), rectangle \(index), covering \(covering)")
                }
            }
        }
    }
}
