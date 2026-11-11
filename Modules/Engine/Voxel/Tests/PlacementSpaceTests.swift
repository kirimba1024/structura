import Formats
import Voxel
import WorldModel
import XCTest

final class PlacementSpaceTests: XCTestCase {
    func testProtectedSpaceBecomesExplicitAirAndExteriorStaysOmittedAcrossNativeExport() throws {
        let source = courtyard()
        let original = source.indices
        var counts: [Int] = []
        for space in PlacementSpace.allCases {
            let prepared = try space.prepare(source)
            let value = prepared.value
            let root = try StructureFormat.root(value, spongeVersion: nil)
            let restored = try StructureFormat.read(root)
            XCTAssertEqual(restored.size, value.size)
            for index in value.indices.indices {
                let expected = value.indices[index]
                let actual = restored.indices[index]
                if expected == BlockClipboard.omitted {
                    XCTAssertEqual(actual, BlockClipboard.omitted)
                } else {
                    XCTAssertEqual(restored.palette[Int(actual)], value.palette[Int(expected)])
                }
            }
            let offset = BlockPosition.zero - prepared.offset
            XCTAssertEqual(value.state(offset + SIMD3(4, 2, 4)), .air)
            XCTAssertEqual(value.state(offset + SIMD3(1, 2, 4))?.name, "minecraft:stone")
            let points = value.indices.indices.filter { value.indices[$0] != BlockClipboard.omitted }.map {
                SIMD3($0 % value.size.x, $0 / (value.size.x * value.size.z), $0 / value.size.x % value.size.z)
            }
            for axis in 0..<3 {
                XCTAssertEqual(points.map { $0[axis] }.min(), 0)
                XCTAssertEqual(points.map { $0[axis] }.max(), value.size[axis] - 1)
            }
            let skipped = offset + SIMD3(4, 1, 4)
            XCTAssertNil(value.state(skipped))
            counts.append(value.indices.filter { $0 != BlockClipboard.omitted && value.palette[Int($0)].isAir }.count)
            XCTAssertEqual(value.objects.first?.position, source.objects.first!.position + offset)
            XCTAssertEqual(value.objects.first?.data["Foreign"], source.objects.first?.data["Foreign"])
            XCTAssertEqual(value.entities?.first?["Foreign"], source.entities?.first?["Foreign"])
            XCTAssertEqual(try EntityTree.position(value.entities!.first!), try EntityTree.position(source.entities!.first!) + offset.vector)
        }
        XCTAssertLessThan(counts[0], counts[1])
        XCTAssertLessThan(counts[1], counts[2])
        XCTAssertEqual(source.indices, original)
    }

    func testCancelledPreparationAndEmptySourceAreExplicitFailures() throws {
        XCTAssertThrowsError(try PlacementSpace.envelope.prepare(courtyard(), check: { throw CancellationError() })) {
            XCTAssertTrue($0 is CancellationError)
        }
        let empty = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        XCTAssertThrowsError(try PlacementSpace.envelope.prepare(empty))
    }

    private func courtyard() -> BlockClipboard {
        let size = SIMD3(9, 6, 9)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<5 {
            for z in 1...7 {
                for x in 1...7 where y == 0 || x == 1 || x == 7 || z == 1 || z == 7 { indices[x + z * size.x + y * size.x * size.z] = 1 }
            }
        }
        indices[4 + 4 * size.x + size.x * size.z] = BlockClipboard.omitted
        indices[2 + 2 * size.x + size.x * size.z] = 2
        let foreign = NBT.compound(["exact": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])])
        let object = BlockEntity(position: .init(x: 2, y: 1, z: 2), data: .compound(["id": .string("minecraft:chest"), "Foreign": foreign]))
        let entity = NBT.compound([
            "id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(3.5), .double(1), .double(3.5)]), "Foreign": foreign,
        ])
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:chest", properties: [:])],
            indices: indices, objects: [object], entities: [entity])
    }
}
