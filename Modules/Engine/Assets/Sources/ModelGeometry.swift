import Foundation
import WorldModel
import simd

package enum ModelGeometry {
    package static let names = BlockDirection.faces.map(\.rawValue)
    package static let normals: [SIMD3<Float>] = BlockDirection.faces.map { SIMD3<Float>($0.vector) }

    package static func points(_ face: Int, lo: SIMD3<Float>, hi: SIMD3<Float>) -> [SIMD3<Float>] {
        let unit: [SIMD3<Float>]
        switch face {
        case 0: unit = [SIMD3(0, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 1, 1), SIMD3(0, 1, 0)]
        case 1: unit = [SIMD3(1, 0, 1), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(1, 1, 1)]
        case 2: unit = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(0, 0, 1)]
        case 3: unit = [SIMD3(0, 1, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        case 4: unit = [SIMD3(1, 0, 0), SIMD3(0, 0, 0), SIMD3(0, 1, 0), SIMD3(1, 1, 0)]
        default: unit = [SIMD3(0, 0, 1), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(0, 1, 1)]
        }
        return unit.map { lo + $0 * (hi - lo) }
    }

    package static func rotate(_ point: SIMD3<Float>, axis: Int, degrees: Float) -> SIMD3<Float> {
        let angle = degrees * .pi / 180
        let c = cos(angle)
        let s = sin(angle)
        switch axis {
        case 0: return SIMD3(point.x, point.y * c - point.z * s, point.y * s + point.z * c)
        case 1: return SIMD3(point.x * c + point.z * s, point.y, -point.x * s + point.z * c)
        default: return SIMD3(point.x * c - point.y * s, point.x * s + point.y * c, point.z)
        }
    }

    package static func turn(_ point: SIMD3<Float>, x: Int, y: Int, z: Int = 0) -> SIMD3<Float> {
        rotate(rotate(rotate(point, axis: 0, degrees: -Float(x)), axis: 1, degrees: -Float(y)), axis: 2, degrees: -Float(z))
    }

    package static func direction(_ normal: SIMD3<Float>) -> Int {
        normals.indices.max { simd_dot(normals[$0], normal) < simd_dot(normals[$1], normal) }!
    }

    package static func uvLock(_ face: Int, x: Int, y: Int, z: Int = 0) -> Int {
        let local = points(face, lo: .zero, hi: SIMD3(repeating: 1))
        let world = points(direction(turn(normals[face], x: x, y: y, z: z)), lo: .zero, hi: SIMD3(repeating: 1))
        let u = turn(local[1] - local[0], x: x, y: y, z: z)
        let v = turn(local[3] - local[0], x: x, y: y, z: z)
        let targetU = world[1] - world[0]
        let targetV = world[3] - world[0]
        return [(u, v), (v, -u), (-u, -v), (-v, u)].firstIndex { simd_length_squared($0.0 - targetU) + simd_length_squared($0.1 - targetV) < 0.001 } ?? 0
    }

    package static func defaultUV(_ face: Int, lo: SIMD3<Float>, hi: SIMD3<Float>) -> [Float] {
        switch face {
        case 0: [lo.z, 16 - hi.y, hi.z, 16 - lo.y]
        case 1: [16 - hi.z, 16 - hi.y, 16 - lo.z, 16 - lo.y]
        case 2: [lo.x, 16 - hi.z, hi.x, 16 - lo.z]
        case 3: [lo.x, lo.z, hi.x, hi.z]
        case 4: [16 - hi.x, 16 - hi.y, 16 - lo.x, 16 - lo.y]
        default: [lo.x, 16 - hi.y, hi.x, 16 - lo.y]
        }
    }

    package static func mask(_ points: [SIMD3<Float>], face: Int, covering: Bool) -> FaceMask {
        let axis = face / 2
        let plane = Float(face % 2)
        guard points.allSatisfy({ abs($0[axis] - plane) < 0.0001 }) else { return FaceMask() }
        let a = axis == 0 ? 2 : 0
        let b = axis == 1 ? 2 : 1
        let u = points.map { $0[a] * 16 }
        let v = points.map { $0[b] * 16 }
        let loU = u.min()!
        let hiU = u.max()!
        let loV = v.min()!
        let hiV = v.max()!
        guard loU >= -0.0001, hiU <= 16.0001, loV >= -0.0001, hiV <= 16.0001,
            points.allSatisfy({
                (abs($0[a] * 16 - loU) < 0.0001 || abs($0[a] * 16 - hiU) < 0.0001) && (abs($0[b] * 16 - loV) < 0.0001 || abs($0[b] * 16 - hiV) < 0.0001)
            })
        else { return FaceMask() }
        let x0 = max(0, Int(covering ? floor(loU + 0.0001) : ceil(loU - 0.0001)))
        let x1 = min(16, Int(covering ? ceil(hiU - 0.0001) : floor(hiU + 0.0001)))
        let y0 = max(0, Int(covering ? floor(loV + 0.0001) : ceil(loV - 0.0001)))
        let y1 = min(16, Int(covering ? ceil(hiV - 0.0001) : floor(hiV + 0.0001)))
        guard x1 > x0, y1 > y0 else { return FaceMask() }
        var mask = FaceMask()
        let row = ((UInt64(1) << (x1 - x0)) - 1) << x0
        let repeated = row * 0x0001_0001_0001_0001
        for word in (y0 / 4)...((y1 - 1) / 4) {
            let lower = max(0, y0 - word * 4) * 16
            let upper = min(4, y1 - word * 4) * 16
            mask.bits[word] = repeated & (UInt64.max << lower) & (upper == 64 ? UInt64.max : (UInt64(1) << upper) - 1)
        }
        return mask
    }
}
