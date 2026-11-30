import Formats
import Voxel
import WorldModel
import XCTest

final class StructureEnvelopeTests: XCTestCase {
    func testRoomsAndOpeningsAreProtectedWithoutCapturedTerrainAndVegetation() throws {
        let source = house()
        let original = source.indices
        let envelope = try XCTUnwrap(StructureEnvelope.compute(source))
        for point in [SIMD3(9, 3, 8), SIMD3(9, 6, 8), SIMD3(9, 2, 5), SIMD3(6, 4, 8)] {
            XCTAssertTrue(contains(envelope, point), "Room or opening \(point)")
        }
        for point in [SIMD3(1, 0, 2), SIMD3(1, 1, 2), SIMD3(1, 2, 2), SIMD3(1, 3, 2), SIMD3(16, 2, 13), SIMD3(3, 4, 8)] {
            XCTAssertFalse(contains(envelope, point), "Captured landscape \(point)")
        }
        XCTAssertTrue(contains(envelope, SIMD3(6, 3, 8)))
        XCTAssertTrue(contains(envelope, SIMD3(9, 8, 8)))
        XCTAssertEqual(source.indices, original)
    }

    func testTwoBuildingsDoNotTurnTheirSharedCapturedYardIntoOneRoom() throws {
        let building = house()
        let size = SIMD3(33, building.size.y, building.size.z)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x {
                cells[index(SIMD3(x, 0, z), size)] = 1
                cells[index(SIMD3(x, 1, z), size)] = 2
            }
        }
        for offset in [0, 14] {
            for position in building.indices.indices {
                let state = building.indices[position]
                guard state != 0 else { continue }
                let point = SIMD3(
                    position % building.size.x + offset, position / (building.size.x * building.size.z),
                    position / building.size.x % building.size.z)
                cells[index(point, size)] = state
            }
        }
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: building.palette, indices: cells, objects: [])
        let envelope = try XCTUnwrap(StructureEnvelope.compute(source))
        XCTAssertTrue(contains(envelope, SIMD3(9, 3, 8)))
        XCTAssertTrue(contains(envelope, SIMD3(23, 3, 8)))
        XCTAssertFalse(contains(envelope, SIMD3(16, 1, 8)))
        XCTAssertFalse(contains(envelope, SIMD3(16, 3, 8)))
        XCTAssertFalse(contains(envelope, SIMD3(16, 4, 8)))
    }

    func testNaturalStoneWallsAndFloorsStillProtectTheRoom() throws {
        let source = house(natural: true)
        let envelope = try XCTUnwrap(StructureEnvelope.compute(source))
        for point in [SIMD3(9, 3, 8), SIMD3(9, 6, 8), SIMD3(6, 3, 8), SIMD3(9, 1, 8), SIMD3(9, 8, 8)] {
            XCTAssertTrue(contains(envelope, point), "Natural building \(point)")
        }
        XCTAssertFalse(contains(envelope, SIMD3(1, 1, 2)))
        let block = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state("stone")], indices: [0], objects: [])
        XCTAssertTrue(contains(try XCTUnwrap(StructureEnvelope.compute(block)), .zero))
    }

    func testTinyEnclosedNaturalRoomStillCountsAfterClosingFillsIt() throws {
        let size = SIMD3(15, 5, 5)
        let room = SIMD3(2, 2, 2)
        let terrain = SIMD3(13, 1, 1)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 1...3 {
            for z in 1...3 {
                for x in 1...3 where SIMD3(x, y, z) != room { cells[index(SIMD3(x, y, z), size)] = 1 }
            }
        }
        cells[index(terrain, size)] = 1
        let closed = try VoxelMorphology.closed(cells.map { $0 != 0 }, size: size, radius: StructureEnvelope.envelopeRadius)
        XCTAssertTrue(closed[index(room, size)])
        let source = BlockClipboard(dataVersion: 3955, size: size, palette: [.air, state("stone")], indices: cells, objects: [])
        let envelope = try XCTUnwrap(StructureEnvelope.compute(source))
        XCTAssertTrue(contains(envelope, room))
        XCTAssertFalse(contains(envelope, terrain))
    }

    func testVegetationCannotBecomeTheWallsOfAnOutdoorRoom() throws {
        let size = SIMD3(13, 5, 13)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x { cells[index(SIMD3(x, 0, z), size)] = 1 }
        }
        for y in 1...3 {
            for z in 3...9 {
                for x in 3...9 where x == 3 || x == 9 || z == 3 || z == 9 {
                    cells[index(SIMD3(x, y, z), size)] = (x == 3 || x == 9) && (z == 3 || z == 9) ? 2 : 3
                }
            }
        }
        let source = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, state("grass_block"), state("oak_fence"), state("tall_grass")], indices: cells, objects: [])
        let envelope = try XCTUnwrap(StructureEnvelope.compute(source))
        XCTAssertFalse(contains(envelope, SIMD3(6, 2, 6)))
        XCTAssertTrue(contains(envelope, SIMD3(3, 2, 3)))
        let weeds = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [state("short_grass")], indices: [0], objects: [])
        XCTAssertNil(try StructureEnvelope.compute(weeds))
        XCTAssertNil(try StructureEnvelope.groundLevel(weeds))
    }

    func testCopyAndGenerationShareProtectionWithoutDeletingOriginalBlocksOrInventingMissingAir() throws {
        let base = house()
        let missing = SIMD3(8, 3, 8)
        var cells = base.indices
        cells[index(missing, base.size)] = BlockClipboard.omitted
        let source = BlockClipboard(dataVersion: base.dataVersion, size: base.size, palette: base.palette, indices: cells, objects: base.objects)
        let original = source.indices
        let prepared = try PlacementSpace.envelope.prepare(source)
        let offset = BlockPosition.zero - prepared.offset
        XCTAssertEqual(prepared.value.state(offset + SIMD3(9, 3, 8)), .air)
        XCTAssertNil(prepared.value.state(offset + SIMD3(1, 4, 2)))
        XCTAssertNil(prepared.value.state(offset + missing))
        for point in [SIMD3(1, 0, 2), SIMD3(1, 1, 2), SIMD3(1, 2, 2), SIMD3(9, 1, 8)] {
            XCTAssertEqual(prepared.value.state(offset + point), source.state(BlockPosition(x: point.x, y: point.y, z: point.z)))
        }
        let restored = try StructureFormat.read(StructureFormat.root(prepared.value, spongeVersion: nil))
        for index in prepared.value.indices.indices {
            let expected = prepared.value.indices[index]
            let actual = restored.indices[index]
            if expected == BlockClipboard.omitted {
                XCTAssertEqual(actual, BlockClipboard.omitted)
            } else {
                XCTAssertEqual(restored.palette[Int(actual)], prepared.value.palette[Int(expected)])
            }
        }
        let generation = try StructureGeneration.prepare(source)
        for point in [SIMD3(9, 3, 8), SIMD3(9, 6, 8), SIMD3(9, 2, 5)] {
            let context = BlockPosition(x: point.x, y: point.y, z: point.z) + generation.sourceOffset
            XCTAssertTrue(generation.protected[index(SIMD3(context.x, context.y, context.z), generation.size)])
        }
        let exterior = BlockPosition(x: 1, y: 4, z: 2) + generation.sourceOffset
        XCTAssertFalse(generation.protected[index(SIMD3(exterior.x, exterior.y, exterior.z), generation.size)])
        XCTAssertEqual(source.indices, original)
    }

    func testUnknownMaterialAtTheSelectionEdgeIsKeptAsBuildingContent() throws {
        let base = house()
        var palette = base.palette
        palette.append(BlockState(name: "example:carved_wall", properties: ["axis": "y"]))
        var cells = base.indices
        let point = SIMD3(0, 7, 0)
        cells[index(point, base.size)] = UInt32(palette.count - 1)
        let source = BlockClipboard(dataVersion: base.dataVersion, size: base.size, palette: palette, indices: cells, objects: [])
        XCTAssertTrue(contains(try XCTUnwrap(StructureEnvelope.compute(source)), point))
        let prepared = try PlacementSpace.envelope.prepare(source)
        XCTAssertEqual(prepared.value.state(BlockPosition.zero - prepared.offset + point), palette.last)
    }

    private func house(natural: Bool = false) -> BlockClipboard {
        let size = SIMD3(19, 10, 17)
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for z in 0..<size.z {
            for x in 0..<size.x {
                cells[index(SIMD3(x, 0, z), size)] = 1
                cells[index(SIMD3(x, 1, z), size)] = 2
            }
        }
        for y in 2...8 {
            for z in 5...11 {
                for x in 6...12 where y == 5 || y == 8 || x == 6 || x == 12 || z == 5 || z == 11 {
                    cells[index(SIMD3(x, y, z), size)] = 3
                }
            }
        }
        for y in 2...3 { cells[index(SIMD3(9, y, 5), size)] = 0 }
        for y in 4...5 { cells[index(SIMD3(6, y, 8), size)] = 0 }
        for z in 2...14 {
            for x in 1...3 {
                cells[index(SIMD3(x, 2, z), size)] = 4
                cells[index(SIMD3(x, 3, z), size)] = 5
            }
        }
        cells[index(SIMD3(16, 2, 13), size)] = 6
        cells[index(SIMD3(10, 2, 9), size)] = 6
        return BlockClipboard(
            dataVersion: 3955, size: size,
            palette: [
                .air, state("dirt"), state("grass_block"), state(natural ? "stone" : "cobblestone"), state("tall_grass", ["half": "lower"]),
                state("tall_grass", ["half": "upper"]), state("dandelion"),
            ], indices: cells, objects: [])
    }

    private func contains(_ envelope: StructureEnvelope, _ point: SIMD3<Int>) -> Bool {
        let local = point &+ envelope.offset
        return envelope.envelope[index(local, envelope.size)]
    }

    private func index(_ point: SIMD3<Int>, _ size: SIMD3<Int>) -> Int { point.x + point.z * size.x + point.y * size.x * size.z }

    private func state(_ path: String, _ properties: [String: String] = [:]) -> BlockState {
        BlockState(name: "minecraft:" + path, properties: properties)
    }
}
