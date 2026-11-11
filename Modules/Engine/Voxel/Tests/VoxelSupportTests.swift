import Voxel
import WorldModel
import XCTest

final class VoxelSupportTests: XCTestCase {
    func testOverhangAndDiagonalSupportAgreeInBothReports() throws {
        for (size, indices, expected) in [
            (SIMD3(3, 2, 1), [UInt32(1), 0, 0, 1, 1, 1], 0),
            (SIMD3(2, 2, 1), [UInt32(1), 0, 0, 1], 0),
            (SIMD3(1, 3, 1), [UInt32(1), 0, 1], 1),
            (SIMD3(2, 3, 1), [UInt32(1), 0, 0, 0, 0, 1], 1),
            (SIMD3(1, 3, 1), [UInt32(0), 0, 0], 0),
            (SIMD3(1, 3, 1), [UInt32.max, .max, .max], 0),
        ] {
            let value = clipboard(size, indices)
            let grid = try VoxelGrid(value)
            let support = try VoxelSupport.measure(grid.solid, size: size)
            XCTAssertEqual(support.floating, expected)
            let aesthetic = try AestheticAnalysis.report(value)
            let structure = try StructureAnalysis.report(value, path: "synthetic")
            XCTAssertEqual(aesthetic.floatingBlocks, expected)
            XCTAssertEqual(aesthetic.floatingShare, support.floatingShare)
            XCTAssertEqual(structure.floatingFraction, support.floatingShare, accuracy: 0.00005)
        }
    }

    func testAllSmallMasksMatchAnIndependentSupportFloodAndIgnorePadding() throws {
        for size in [SIMD3(2, 2, 2), SIMD3(1, 4, 2), SIMD3(4, 2, 1)] {
            for mask in 0..<256 {
                let plane = size.x * size.z
                let solid = (0..<8).map { mask & (1 << $0) != 0 }
                let actual = try VoxelSupport.measure(solid, size: size)
                var reachable = Set<Int>()
                if let first = solid.firstIndex(of: true) {
                    let bottom = first / plane
                    reachable = Set(solid.indices.filter { solid[$0] && $0 / plane == bottom })
                    var previous = Set<Int>()
                    while previous != reachable {
                        previous = reachable
                        for i in solid.indices where solid[i] && !reachable.contains(i) {
                            let p = SIMD3(i % size.x, i / plane, i / size.x % size.z)
                            if previous.contains(where: { j in
                                let q = SIMD3(j % size.x, j / plane, j / size.x % size.z)
                                return (0..<3).allSatisfy { abs(p[$0] - q[$0]) <= 1 }
                            }) {
                                reachable.insert(i)
                            }
                        }
                    }
                }
                XCTAssertEqual(actual.supported, reachable.count, "mask \(mask)")
                XCTAssertEqual(actual.occupied, solid.filter { $0 }.count)
                let padded = [Bool](repeating: false, count: plane) + solid + [Bool](repeating: false, count: plane)
                let shifted = try VoxelSupport.measure(padded, size: SIMD3(size.x, size.y + 2, size.z))
                XCTAssertEqual(shifted.supported, actual.supported)
                XCTAssertEqual(shifted.floating, actual.floating)
            }
        }
        XCTAssertThrowsError(try VoxelSupport.measure([true], size: SIMD3(repeating: 1), check: { throw CancellationError() }))
    }

    private func clipboard(_ size: SIMD3<Int>, _ indices: [UInt32]) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
    }
}
