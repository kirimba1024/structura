import Foundation
import WorldModel
import simd

package struct VolumeSection: Equatable, Sendable {
    package var axis: Int
    package var position: Int
    package var reversed: Bool

    package init(axis: Int, position: Int, reversed: Bool = false) {
        self.axis = axis
        self.position = position
        self.reversed = reversed
    }

    package func contains(_ point: SIMD3<Int>) -> Bool {
        guard (0..<3).contains(axis) else { return false }
        return reversed ? point[axis] >= position : point[axis] < position
    }
}

package struct VolumeOverlay: Sendable {
    package struct Field: Sendable {
        package let id = UUID()
        package let size: SIMD3<Int>
        package let cells: [UInt8]
        package init(size: SIMD3<Int>, cells: [UInt8]) {
            self.size = size
            self.cells = cells
        }
    }

    package struct Part: Sendable {
        package let points: [SIMD4<Float>]
        package let color: SIMD4<Float>
        package let kind: UInt32
        package let bounds: (lower: SIMD3<Float>, upper: SIMD3<Float>)?
        package init(points: [SIMD4<Float>], color: SIMD4<Float>, kind: UInt32 = 0) {
            self.points = points
            self.color = color
            self.kind = kind
            if points.isEmpty {
                bounds = nil
            } else {
                let lower = points.reduce(SIMD4<Float>(repeating: .infinity), simd_min)
                let upper = points.reduce(SIMD4<Float>(repeating: -.infinity), simd_max)
                bounds = (SIMD3(lower.x, lower.y, lower.z), SIMD3(upper.x, upper.y, upper.z))
            }
        }
    }

    package static let pointLimit = 262_144
    package static let traversalLimit = 1024
    package static let densityRange = 0.0...0.45
    package static let defaultDensity = 0.24
    package let id = UUID()
    package let origin: BlockPosition
    package let parts: [Part]
    package let field: Field?
    package var geometryBytes: Int { parts.reduce(0) { $0 + $1.points.count * MemoryLayout<SIMD4<Float>>.stride } }
    package var byteCount: Int { geometryBytes + (field?.cells.count ?? 0) }

    package init(origin: BlockPosition, parts: [Part], field: Field? = nil) {
        self.origin = origin
        self.parts = parts
        self.field = field
    }

    package static func surface(
        _ mask: [Bool], size: SIMD3<Int>, maximumPoints: Int = pointLimit, section: VolumeSection? = nil,
        check: @Sendable () throws -> Void = {}
    ) throws -> [SIMD4<Float>] {
        guard section.map({ (0..<3).contains($0.axis) }) != false,
            size.x > 0, size.y > 0, size.z > 0, mask.count / size.x / size.y == size.z, mask.count % size.x == 0,
            mask.count / size.x % size.y == 0
        else { throw WorldError.invalid("Invalid volume overlay dimensions") }
        var points: [SIMD4<Float>] = []
        let strides = SIMD3(1, size.x * size.z, size.x)
        func included(_ point: SIMD3<Int>) -> Bool {
            guard (0..<3).allSatisfy({ point[$0] >= 0 && point[$0] < size[$0] }), section?.contains(point) != false else { return false }
            return mask[point.x + point.z * size.x + point.y * strides.y]
        }
        for axis in 0..<3 {
            let u = (axis + 1) % 3
            let v = (axis + 2) % 3
            for direction in [-1, 1] {
                for plane in 0..<size[axis] {
                    for row in 0..<size[v] {
                        try check()
                        func exposed(_ column: Int) -> Bool {
                            var point = SIMD3<Int>.zero
                            point[axis] = plane
                            point[u] = column
                            point[v] = row
                            guard included(point) else { return false }
                            point[axis] += direction
                            return !included(point)
                        }
                        var column = 0
                        while column < size[u] {
                            if column & 4095 == 0 { try check() }
                            guard exposed(column) else {
                                column += 1
                                continue
                            }
                            let start = column
                            repeat {
                                column += 1
                                if column & 4095 == 0 { try check() }
                            } while column < size[u] && exposed(column)
                            guard points.count + 6 <= maximumPoints else {
                                throw WorldError.invalid("3D volume layers exceed the geometry budget. Turn off a layer or reduce the structure dimensions.")
                            }
                            var a = SIMD4<Float>(repeating: 0)
                            a.w = Float(axis * 2 + (direction > 0 ? 1 : 0))
                            a[axis] = Float(plane + (direction > 0 ? 1 : 0))
                            a[u] = Float(start)
                            a[v] = Float(row)
                            var b = a
                            b[u] = Float(column)
                            var c = b
                            c[v] += 1
                            var d = a
                            d[v] += 1
                            points += direction > 0 ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
                        }
                    }
                }
            }
        }
        return points
    }
}
