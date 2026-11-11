import Foundation
import WorldModel

package enum LitematicCoverage {
    package static func additions(_ value: BlockClipboard, occupied: [(SIMD3<Int>, SIMD3<Int>)]) throws -> [(SIMD3<Int>, SIMD3<Int>)] {
        try value.validate()
        let size = value.size
        guard occupied.count <= 4096,
            occupied.allSatisfy({ low, span in
                (0..<3).allSatisfy { low[$0] >= 0 && span[$0] > 0 && span[$0] <= size[$0] && low[$0] <= size[$0] - span[$0] }
            })
        else { throw WorldError.invalid("Litematic region is outside the structure") }
        var available = value.indices.map { $0 != BlockClipboard.omitted }
        func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + z * size.x + y * size.x * size.z }
        for (low, span) in occupied {
            for y in low.y..<(low.y + span.y) {
                for z in low.z..<(low.z + span.z) {
                    available.replaceSubrange(index(low.x, y, z)..<index(low.x + span.x, y, z), with: repeatElement(false, count: span.x))
                }
            }
        }
        var result: [(SIMD3<Int>, SIMD3<Int>)] = []
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where available[index(x, y, z)] {
                    var endX = x + 1
                    var endZ = z + 1
                    var endY = y + 1
                    while endX < size.x && available[index(endX, y, z)] { endX += 1 }
                    while endZ < size.z && (x..<endX).allSatisfy({ available[index($0, y, endZ)] }) { endZ += 1 }
                    while endY < size.y && (z..<endZ).allSatisfy({ row in (x..<endX).allSatisfy { available[index($0, endY, row)] } }) { endY += 1 }
                    for rowY in y..<endY {
                        for rowZ in z..<endZ {
                            available.replaceSubrange(index(x, rowY, rowZ)..<index(endX, rowY, rowZ), with: repeatElement(false, count: endX - x))
                        }
                    }
                    result.append((SIMD3(x, y, z), SIMD3(endX - x, endY - y, endZ - z)))
                    guard result.count + occupied.count <= 4096 else { throw WorldError.invalid("Sparse Litematic edits exceed 4096 regions") }
                }
            }
        }
        return result
    }
}
