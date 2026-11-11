import Formats
import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
import zlib

@testable import WorldModel

final class AlgorithmAuditTests: XCTestCase {
    func testRecencyPreservesPolicyAcrossHitsReplacementRemovalAndReuse() {
        var order = RecencyOrder<Int>()
        for i in 0..<3209 { order.touch(i) }
        order.touch(0)
        order.touch(1)
        order.touch(0)
        XCTAssertEqual(order.oldest, 2)
        XCTAssertEqual(order.count, 3209)
        order.remove(2)
        order.remove(2)
        order.remove(0)
        XCTAssertEqual(order.oldest, 3)
        for i in 3..<3209 {
            XCTAssertEqual(order.oldest, i)
            order.remove(i)
        }
        XCTAssertEqual(order.oldest, 1)
        order.remove(1)
        XCTAssertNil(order.oldest)
        XCTAssertEqual(order.count, 0)
        order.touch(42)
        order.removeAll()
        order.touch(7)
        XCTAssertEqual(order.oldest, 7)
        XCTAssertEqual(order.count, 1)
    }

    func testLongThinVolumeKeepsExactDistancesAndNearestFeatureBeyondInt32() throws {
        let size = SIMD3(50_000, 1, 1)
        var features = [Bool](repeating: false, count: size.x)
        features[0] = true
        let distances = try VoxelMorphology.squaredDistances(to: features, size: size)
        XCTAssertEqual(distances.last, 2_499_900_001)
        XCTAssertEqual(try VoxelMorphology.nearestFeatures(features, size: size).last, 0)
        XCTAssertEqual(try VoxelMorphology.dilated(features, size: size, radius: 7).filter { $0 }.count, 8)
        XCTAssertTrue(try VoxelMorphology.squaredDistances(to: [false, false], size: SIMD3(2, 1, 1)).allSatisfy { $0 == VoxelMorphology.unreachable })
    }

    func testDiagnosticPaddingIsRejectedBeforeOversizedAllocation() throws {
        let size = SIMD3(100_000, 1, 1)
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [BlockState(name: "minecraft:stone", properties: [:])],
            indices: [UInt32](repeating: 0, count: size.x), objects: [])
        XCTAssertThrowsError(try StructureEnvelope.compute(value))
        XCTAssertNoThrow(try value.validate())
        XCTAssertEqual(try StructureEnvelope.groundLevel(value), 0)
    }

    func testSparseAndDenseLightCoverageMatchesIndependentEuclideanOracle() throws {
        let size = SIMD3(9, 5, 7)
        let count = size.x * size.y * size.z
        for stride in [1, 3, 31, count + 1] {
            let features = (0..<count).map { $0 % stride == 0 }
            let air = (0..<count).map { $0 % 7 != 0 }
            let lights = features.indices.filter { features[$0] }
            for radius in [1, 3, 7] {
                let expected = air.indices.filter { index in
                    guard air[index] else { return false }
                    let a = SIMD3(index % size.x, index / (size.x * size.z), index / size.x % size.z)
                    return lights.contains { light in
                        let b = SIMD3(light % size.x, light / (size.x * size.z), light / size.x % size.z)
                        let delta = a &- b
                        return delta.x * delta.x + delta.y * delta.y + delta.z * delta.z <= radius * radius
                    }
                }.count
                let actual = try LightCoverage.measure(features, air: air, size: size, radius: radius)
                XCTAssertEqual(actual.lights, lights.count)
                XCTAssertEqual(actual.covered, expected)
            }
        }
    }

    func testBoundedCompressionKeepsTheExactLevelNineMetricAcrossInputChunks() throws {
        let size = SIMD3(2048, 4, 2)
        let count = size.x * size.y * size.z
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: (0..<count).map { $0 % 11 == 0 ? .max : $0 % 3 == 0 ? 0 : 1 }, objects: [])
        let solid = try VoxelGrid(value).solid
        var raw = Data()
        for x in 0..<size.x {
            for y in 0..<size.y {
                for z in 0..<size.z {
                    let i = x + z * size.x + y * size.x * size.z
                    guard solid[i] else { continue }
                    for n in [UInt32(x), UInt32(y), UInt32(z), value.indices[i]] { withUnsafeBytes(of: n.bigEndian) { raw.append(contentsOf: $0) } }
                }
            }
        }
        var length = compressBound(uLong(raw.count))
        var output = Data(count: Int(length))
        let status = output.withUnsafeMutableBytes { target in
            raw.withUnsafeBytes { source in
                compress2(target.bindMemory(to: Bytef.self).baseAddress, &length, source.bindMemory(to: Bytef.self).baseAddress, uLong(raw.count), 9)
            }
        }
        XCTAssertEqual(status, Z_OK)
        XCTAssertEqual(try StructureCompression.ratio(value, solid: solid), Double(length) / Double(raw.count))
        XCTAssertEqual(try StructureCompression.ratio(value, solid: [Bool](repeating: false, count: count)), 0)
    }

    func testPartitionedClipboardKeepsNBTAndPassengerOwnershipAcrossNegativeOriginAndSections() throws {
        let size = SIMD3(33, 18, 2)
        let origin = BlockPosition(x: -17, y: -1, z: -1)
        let positions = [BlockPosition(x: 0, y: 0, z: 0), .init(x: 16, y: 16, z: 1), .init(x: 32, y: 17, z: 1)]
        let objects = positions.map { BlockEntity(position: $0, data: .compound(["id": .string("example:machine"), "Custom": .long(91)])) }
        let entities = positions.enumerated().map { index, p -> NBT in
            .compound([
                "id": .string("minecraft:pig"), "UUID": .ints([0, 0, 0, Int32(index + 1)]),
                "Pos": .list(type: 6, [.double(Double(p.x) + 0.5), .double(Double(p.y)), .double(Double(p.z) + 0.5)]), "Custom": .long(92),
                "Passengers": .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:chicken"), "UUID": .ints([0, 0, 0, Int32(index + 101)]),
                            "Pos": .list(type: 6, [.double(Double(p.x) + 0.5), .double(Double(p.y) + 1), .double(Double(p.z) + 0.5)]),
                        ])
                    ]),
            ])
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [BlockState(name: "example:machine", properties: [:])],
            indices: [UInt32](repeating: 0, count: size.x * size.y * size.z), objects: objects, entities: entities)
        let columns = try ClipboardColumns.build(value, at: origin)
        XCTAssertEqual(columns.values.flatMap(\.blockEntities).count, objects.count)
        for object in objects {
            let expected = object.moved(to: object.position + origin)
            XCTAssertTrue(columns[expected.position.column]!.blockEntities.contains(expected))
        }
        let roots = try EntityTree.translated(entities, by: origin.vector)
        for root in roots {
            let column = columns[try EntityTree.block(root).column]!
            XCTAssertTrue(try EntityTree.roots(column.entities).contains(root))
        }
    }
}
