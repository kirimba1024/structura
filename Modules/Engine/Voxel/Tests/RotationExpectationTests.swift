import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class RotationExpectationTests: XCTestCase {
    func testAmethystTurnsMapAllSixFacingsAndPreserveWaterlogging() throws {
        let catalog = try BlockCatalog.shared.get()
        let definition = try XCTUnwrap(catalog.blocks["minecraft:amethyst_cluster"])
        for axis in BlockAxis.allCases {
            for facing in ["up", "down", "north", "south", "east", "west"] {
                let initial = BlockState(name: "minecraft:amethyst_cluster", properties: ["facing": facing, "waterlogged": "true"])
                var state = initial
                for _ in 0..<4 {
                    state = try BlockTransform(axis: axis, mirror: false).state(state, allowed: definition.properties.mapValues(Set.init))
                    XCTAssertEqual(state.properties["waterlogged"], "true")
                    XCTAssertTrue(definition.properties["facing"]?.contains(state.properties["facing"] ?? "") == true)
                }
                XCTAssertEqual(state, initial)
            }
        }
    }

    func testHorizontalFacingBlocksNeverOfferTiltEvenWhenTheirFacingIsParallelToTheAxis() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        for facing in ["north", "south", "east", "west"] {
            var properties = try XCTUnwrap(catalog.blocks["minecraft:end_portal_frame"]).defaults
            properties["facing"] = facing
            let state = BlockState(name: "minecraft:end_portal_frame", properties: properties)
            let clipboard = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(repeating: 1), palette: [state], indices: [0], objects: [])
            XCTAssertEqual(try clipboard.supportedRotationAxes(allowed: allowed), [.y])
            for axis in [BlockAxis.x, .z] {
                XCTAssertThrowsError(try clipboard.transformed(BlockTransform(axis: axis, mirror: false), allowed: allowed))
            }
        }
        let piston = try catalog.state("minecraft:piston")
        let clipboard = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(repeating: 1), palette: [piston], indices: [0], objects: [])
        XCTAssertEqual(try clipboard.supportedRotationAxes(allowed: allowed), Set(BlockAxis.allCases))
    }

    func testRotationAxesIncludeEveryStateAndBlockEntityAndRespectCancellation() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        let states = [try catalog.state("minecraft:oak_log"), try catalog.state("minecraft:oak_stairs")]
        let mixed = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(2, 1, 1), palette: states, indices: [0, 1], objects: [])
        XCTAssertEqual(try mixed.supportedRotationAxes(allowed: allowed), [.y])
        let head = BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:player_head"), "Rot": .byte(0)]))
        let withObject = BlockClipboard(dataVersion: catalog.dataVersion, size: SIMD3(repeating: 1), palette: [states[0]], indices: [0], objects: [head])
        XCTAssertEqual(try withObject.supportedRotationAxes(allowed: allowed), [.y])
        XCTAssertThrowsError(try mixed.supportedRotationAxes(allowed: allowed, check: { throw CancellationError() })) { error in
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testOneQuarterTurnHasKnownDirectionsAndRelatedProperties() throws {
        let catalog = try BlockCatalog.shared.get()
        let cases: [(BlockAxis, String, [String: String], [String: String])] = [
            (.x, "minecraft:oak_log", ["axis": "y"], ["axis": "z"]),
            (.z, "minecraft:oak_log", ["axis": "y"], ["axis": "x"]),
            (.x, "minecraft:piston", ["facing": "north", "extended": "true"], ["facing": "up", "extended": "true"]),
            (.z, "minecraft:piston", ["facing": "east", "extended": "true"], ["facing": "up", "extended": "true"]),
            (.x, "minecraft:observer", ["facing": "down", "powered": "true"], ["facing": "north", "powered": "true"]),
            (.z, "minecraft:observer", ["facing": "down", "powered": "true"], ["facing": "east", "powered": "true"]),
            (.x, "minecraft:jigsaw", ["orientation": "north_up"], ["orientation": "up_south"]),
            (.z, "minecraft:jigsaw", ["orientation": "up_east"], ["orientation": "west_up"]),
        ]
        for (axis, name, properties, expected) in cases {
            let definition = try XCTUnwrap(catalog.blocks[name])
            for (key, value) in properties { XCTAssertTrue(definition.properties[key]?.contains(value) == true) }
            for (key, value) in expected { XCTAssertTrue(definition.properties[key]?.contains(value) == true) }
            let actual = try BlockTransform(axis: axis, mirror: false).state(
                BlockState(name: name, properties: properties), allowed: definition.properties.mapValues(Set.init))
            XCTAssertEqual(actual, BlockState(name: name, properties: expected), "\(axis) quarter turn of \(name): \(properties)")
        }
    }

    func testAsymmetricClipboardQuarterTurnsPreserveKnownCellsAndTypedNBT() throws {
        let positions = [
            BlockPosition(x: 0, y: 0, z: 0), .init(x: 1, y: 0, z: 4), .init(x: 0, y: 2, z: 1),
            .init(x: 1, y: 1, z: 3), .init(x: 1, y: 2, z: 4),
        ]
        let palette = [BlockState.air] + (0..<5).map { BlockState(name: "test:marker_\($0)", properties: [:]) }
        var indices = [UInt32](repeating: 0, count: 30)
        for (index, point) in positions.enumerated() { indices[point.x + point.z * 2 + point.y * 10] = UInt32(index + 1) }
        let custom = NBT.compound([
            "exact": .long(9_007_199_254_740_993), "name": .string("Chest α"),
            "bytes": .bytes(Data([128, 0, 127])), "empty": .list(type: 4, []),
        ])
        let object = BlockEntity(
            position: positions[2],
            data: .compound([
                "id": .string("minecraft:chest"),
                "x": .int(0), "y": .int(2), "z": .int(1), "Custom": custom,
            ]))
        let version = try BlockCatalog.shared.get().dataVersion
        let original = BlockClipboard(dataVersion: version, size: SIMD3(2, 3, 5), palette: palette, indices: indices, objects: [object])
        let cases: [(BlockAxis, SIMD3<Int>, [BlockPosition], NBT)] = [
            (
                .x, SIMD3(2, 5, 3),
                [
                    .init(x: 0, y: 4, z: 0), .init(x: 1, y: 0, z: 0), .init(x: 0, y: 3, z: 2),
                    .init(x: 1, y: 1, z: 1), .init(x: 1, y: 0, z: 2),
                ],
                .compound(["id": .string("minecraft:chest"), "x": .int(0), "y": .int(3), "z": .int(2), "Custom": custom])
            ),
            (
                .z, SIMD3(3, 2, 5),
                [
                    .init(x: 2, y: 0, z: 0), .init(x: 2, y: 1, z: 4), .init(x: 0, y: 0, z: 1),
                    .init(x: 1, y: 1, z: 3), .init(x: 0, y: 1, z: 4),
                ],
                .compound(["id": .string("minecraft:chest"), "x": .int(0), "y": .int(0), "z": .int(1), "Custom": custom])
            ),
        ]
        for (axis, size, expectedPositions, expectedNBT) in cases {
            let rotated = try original.transformed(BlockTransform(axis: axis, mirror: false))
            XCTAssertEqual(rotated.size, size)
            XCTAssertEqual(rotated.indices.count, 30)
            XCTAssertEqual(rotated.indices.filter { $0 != 0 }.count, 5)
            for (index, point) in expectedPositions.enumerated() {
                XCTAssertEqual(rotated.state(point), palette[index + 1], "\(axis) marker \(index) at \(point)")
            }
            XCTAssertEqual(rotated.objects.count, 1)
            XCTAssertEqual(rotated.objects.first?.position, expectedPositions[2])
            XCTAssertEqual(rotated.objects.first?.data, expectedNBT)
        }
        XCTAssertEqual(original.objects, [object])
        XCTAssertEqual(original.size, SIMD3(2, 3, 5))
    }
}
