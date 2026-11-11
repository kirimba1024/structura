import MapsCore
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import WorldModel

final class GroundLayerTests: XCTestCase {
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private let stone = BlockState(name: "minecraft:stone", properties: [:])

    func testLayerUsesAbsoluteHeightMaskAndKeepsDataEntitiesAndOmittedCells() throws {
        let object = BlockEntity(position: .init(x: 0, y: 1, z: 0), data: .compound(["id": .string("mod:machine"), "Unknown": .long(4)]))
        let entity = NBT.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(1.5), .double(1), .double(0.5)])])
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 2, 1), palette: [dirt], indices: [0, 0, 0, 0, 0, 0, 0, BlockClipboard.omitted], objects: [object],
            entities: [entity])
        let result = try GroundLayer.build(source, origin: .init(x: -20, y: -4, z: 7), minimum: -3, maximum: -3, filter: "dirt", replacement: stone)
        XCTAssertEqual(result.changed, 1)
        XCTAssertEqual(result.protected, 2)
        XCTAssertEqual(result.value.state(.init(x: 2, y: 1, z: 0)), stone)
        XCTAssertEqual(result.value.state(.init(x: 2, y: 0, z: 0)), dirt)
        XCTAssertNil(result.value.state(.init(x: 3, y: 1, z: 0)))
        XCTAssertEqual(result.value.objects, source.objects)
        XCTAssertEqual(result.value.entities, source.entities)
        XCTAssertEqual(source.state(.init(x: 2, y: 1, z: 0)), dirt)
    }

    func testManualKeepAllowsNaturalBuildingAndWinsOverRemove() throws {
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(5, 3, 5), palette: [stone], indices: [UInt32](repeating: 0, count: 75), objects: [])
        let result = try GroundSeparation.build(source, guide: nil, keep: "stone & y=-1..-1", remove: "stone", origin: .init(x: 0, y: -2, z: 0))
        XCTAssertEqual(result.removed, 50)
        XCTAssertEqual(result.value.state(.init(x: 2, y: 1, z: 2)), stone)
        XCTAssertNil(result.value.state(.init(x: 2, y: 0, z: 2)))
        XCTAssertNil(result.value.state(.init(x: 2, y: 2, z: 2)))
    }

    func testManualRemoveNeverDeletesStoredBlockDataAndChecksInputs() throws {
        let object = BlockEntity(position: .init(x: 1, y: 0, z: 0), data: .compound(["id": .string("mod:stored")]))
        let source = BlockClipboard(dataVersion: 3955, size: SIMD3(3, 1, 1), palette: [stone], indices: [0, 0, 0], objects: [object])
        let result = try GroundSeparation.build(source, guide: nil, keep: "stone & y=1..2", remove: "stone")
        XCTAssertEqual(result.value.objects, [object])
        XCTAssertEqual(result.value.state(object.position), stone)
        XCTAssertEqual(result.removed, 2)
        XCTAssertThrowsError(try GroundLayer.build(source, origin: .init(x: 0, y: 0, z: 0), minimum: 3, maximum: 2, filter: "", replacement: nil))
        XCTAssertThrowsError(
            try GroundLayer.build(
                source, origin: .init(x: 0, y: 0, z: 0), minimum: 0, maximum: 2, filter: "", replacement: nil, check: { throw CancellationError() }))
    }

    func testDocumentGroundRemovalWritesAirAndPreservesUnknownCellsAndStoredData() throws {
        let object = BlockEntity(position: .init(x: 1, y: 0, z: 0), data: .compound(["id": .string("mod:stored"), "Foreign": .long(42)]))
        let entity = NBT.compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(1.5), .double(0), .double(0.5)])])
        let source = BlockClipboard(
            dataVersion: 3955, size: SIMD3(5, 1, 1), palette: [stone, .air], indices: [0, 0, 1, BlockClipboard.omitted, 0],
            objects: [object], entities: [entity])
        let copied = try GroundSeparation.build(source, guide: nil, remove: "stone")
        let edited = try GroundSeparation.build(source, guide: nil, remove: "stone", asCopy: false)
        XCTAssertEqual(edited.removed, copied.removed)
        for x in [0, 4] {
            let p = BlockPosition(x: x, y: 0, z: 0)
            XCTAssertNil(copied.value.state(p))
            XCTAssertEqual(edited.value.state(p), .air)
        }
        XCTAssertNil(edited.value.state(.init(x: 3, y: 0, z: 0)))
        XCTAssertEqual(edited.value.state(.init(x: 2, y: 0, z: 0)), .air)
        XCTAssertEqual(edited.value.state(object.position), stone)
        XCTAssertEqual(edited.value.objects, source.objects)
        XCTAssertEqual(edited.value.entities, source.entities)
        XCTAssertEqual(source.state(.zero), stone)
    }
}
