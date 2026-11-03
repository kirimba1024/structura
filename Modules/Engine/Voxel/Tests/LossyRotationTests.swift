import Formats
import Voxel
import WorldModel
import XCTest

final class LossyRotationTests: XCTestCase {
    func testEveryCatalogDefaultCanTurnWithoutCreatingAnInvalidBlockState() throws {
        let catalog = try BlockCatalog.shared.get()
        for (name, definition) in catalog.blocks {
            let original = BlockState(name: name, properties: definition.defaults)
            for axis in BlockAxis.allCases {
                let rotated = try BlockTransform(axis: axis, mirror: false, allowLoss: true)
                    .state(original, allowed: definition.properties.mapValues(Set.init))
                XCTAssertEqual(rotated.name, name)
                for (key, value) in rotated.properties {
                    XCTAssertTrue(definition.properties[key]?.contains(value) == true, rotated.identifier)
                }
            }
        }
    }

    func testLogsAndVinesMoveTogetherOnAllAxesWhileOnlyRepresentableOrientationsChange() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        let log = try catalog.state("minecraft:oak_log")
        let vine = try catalog.state("minecraft:vine")
        let original = BlockClipboard(
            dataVersion: catalog.dataVersion, size: SIMD3(2, 3, 1), palette: [log, vine], indices: [0, 1, 0, 1, 0, 1], objects: [])
        XCTAssertEqual(try original.supportedRotationAxes(allowed: allowed, allowLoss: true), BlockAxis.all)
        let cases: [(BlockAxis, SIMD3<Int>, BlockPosition, String)] = [
            (.x, SIMD3(2, 1, 3), .init(x: 1, y: 0, z: 2), "z"),
            (.z, SIMD3(3, 2, 1), .init(x: 0, y: 1, z: 0), "x"),
        ]
        for (axis, size, lastVine, logAxis) in cases {
            let rotated = try original.transformed(.init(axis: axis, mirror: false, allowLoss: true), allowed: allowed)
            XCTAssertEqual(rotated.size, size)
            XCTAssertEqual(rotated.indices.count, 6)
            XCTAssertEqual(rotated.state(lastVine), vine)
            XCTAssertEqual(rotated.palette.first { $0.name == log.name }?.properties["axis"], logAxis)
        }
        XCTAssertEqual(original.palette, [log, vine])
    }

    func testUnsupportedHeadAndCreatureTiltsKeepTypedDataAndDoNotBlockTheSelection() throws {
        let typed = NBT.long(9_007_199_254_740_993)
        let head = BlockState(name: "minecraft:player_head", properties: ["rotation": "7"])
        let object = BlockEntity(
            position: .zero,
            data: .compound([
                "id": .string("minecraft:player_head"), "Rot": .byte(7), "Custom": typed,
            ]))
        let position = NBT.list(type: 6, [.double(0.5), .double(0.5), .double(0.5)])
        let cow = NBT.compound([
            "id": .string("minecraft:cow"), "Pos": position, "Health": .float(20), "Custom": typed,
            "Rotation": .list(type: 5, [.float(0), .float(0)]),
        ])
        let painting = NBT.compound([
            "id": .string("minecraft:painting"), "Pos": position, "Facing": .byte(3), "Custom": typed,
        ])
        let original = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [head], indices: [0], objects: [object], entities: [cow, painting])
        XCTAssertThrowsError(try original.transformed(.init(axis: .x, mirror: false)))
        let rotated = try original.transformed(.init(axis: .x, mirror: false, allowLoss: true))
        XCTAssertEqual(rotated.palette, [head])
        XCTAssertEqual(rotated.objects.first?.data["Rot"], .byte(7))
        XCTAssertEqual(rotated.objects.first?.data["Custom"], typed)
        XCTAssertEqual(rotated.entities?.first?["Health"], .float(20))
        XCTAssertEqual(rotated.entities?.last?["Facing"], .byte(3))
        XCTAssertTrue(rotated.entities?.allSatisfy { $0["Custom"] == typed } == true)
    }

    func testApproximateOrientationDoesNotAcceptMalformedRotationData() {
        let state = BlockState(name: "minecraft:player_head", properties: ["rotation": "invalid"])
        XCTAssertThrowsError(try BlockTransform(axis: .x, mirror: false, allowLoss: true).state(state))
    }
}
