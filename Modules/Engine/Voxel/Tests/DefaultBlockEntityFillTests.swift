import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

final class DefaultBlockEntityFillTests: XCTestCase {
    private let point = BlockPosition(x: -1, y: -1, z: -1)
    private var bounds: BlockSelection { BlockSelection(.init(x: -16, y: -16, z: -16), point) }

    private func column(_ state: BlockState = .air, version: Int = 3955, objects: [BlockEntity] = []) -> ChunkColumn {
        ChunkColumn(
            address: point.column, dataVersion: version,
            sections: [-1: SectionPage(y: -1, palette: [state], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0, blockEntities: objects)
    }

    private func objects(_ changes: [SectionEdit]) -> [BlockPosition: NBT] {
        Dictionary(uniqueKeysWithValues: changes.flatMap(\.addedObjects).map { ($0.position, $0.data) })
    }

    func testPaintCreatesDefaultDataForAllReportedRenderingFamiliesAtNegativeSeams() throws {
        let cases = [
            "chest": "chest", "trapped_chest": "trapped_chest", "ender_chest": "ender_chest", "oak_wall_sign": "sign",
            "bamboo_hanging_sign": "hanging_sign", "red_wall_banner": "banner", "player_head": "skull", "piglin_wall_head": "skull",
            "blue_shulker_box": "shulker_box", "cyan_bed": "bed",
        ]
        for version in [3700, 3837, 3955] {
            for (name, id) in cases {
                let edit = RegionEdit(selection: BlockSelection(point, point), state: try BlockCatalog.resolve(name), cells: [point])
                let source = column(version: version)
                let changes = try BlockFill.changes(in: source, edit: edit)
                XCTAssertEqual(changes.first?.changedCells, [point.index], name)
                let data = try XCTUnwrap(objects(changes)[point], name)
                XCTAssertEqual(data["id"], .string("minecraft:" + id), name)
                XCTAssertEqual(data["x"], .int(-1))
                XCTAssertEqual(data["y"], .int(-1))
                XCTAssertEqual(data["z"], .int(-1))
                XCTAssertTrue(source.blockEntities.isEmpty)
            }
        }
    }

    func testPaletteAndCellPathsCreateExactlyOneObjectPerChangedCellAndHonorFilters() throws {
        let chest = try BlockCatalog.resolve("chest")
        var palette = RegionEdit(selection: bounds, state: chest)
        let cells = try palette.selecting(
            bounds, shape: palette.shape,
            cells: Set((0..<4096).map { BlockPosition(x: -16 + $0 % 16, y: -16 + $0 / 256, z: -16 + ($0 / 16) % 16) }), thickness: palette.thickness)
        for version in [3700, 3837, 3955] {
            let source = column(version: version)
            let fast = try BlockFill.changes(in: source, edit: palette)
            let masked = try BlockFill.changes(in: source, edit: cells)
            XCTAssertEqual(fast.first?.page, masked.first?.page)
            XCTAssertEqual(fast.first?.changedCells.count, 4096)
            XCTAssertEqual(objects(fast), objects(masked))
            XCTAssertEqual(objects(fast).count, 4096)
            for (point, data) in objects(fast) {
                XCTAssertEqual(data["id"], .string("minecraft:chest"))
                XCTAssertEqual(data["x"], .int(Int32(point.x)))
                XCTAssertEqual(data["y"], .int(Int32(point.y)))
                XCTAssertEqual(data["z"], .int(Int32(point.z)))
            }
            palette = try palette.filtered(matching: try BlockCatalog.resolve("stone"), predicate: palette.predicate)
            XCTAssertTrue(try BlockFill.changes(in: source, edit: palette).isEmpty)
            palette = try palette.filtered(matching: nil, predicate: palette.predicate)
        }
    }

    func testShellClearingAndPerCellFillsDoNotAttachBlockDataToAirOrOrdinaryBlocks() throws {
        let chest = try BlockCatalog.resolve("chest")
        let stone = try BlockCatalog.resolve("stone")
        let selection = BlockSelection(.init(x: -3, y: -3, z: -3), point)
        let hollow = RegionEdit(selection: selection, state: chest, shape: .shell, clearInside: true)
        let changes = try BlockFill.changes(in: column(), edit: hollow)
        XCTAssertEqual(objects(changes).count, 26)
        XCTAssertNil(objects(changes)[.init(x: -2, y: -2, z: -2)])
        let expected = Set(
            (0..<27).map { BlockPosition(x: -3 + $0 % 3, y: -3 + $0 / 9, z: -3 + ($0 / 3) % 3) }.filter {
                ($0.x + $0.y + $0.z).isMultiple(of: 2)
            })
        var pattern = BlockPattern(.init(state: stone))
        pattern.overrides = Dictionary(uniqueKeysWithValues: expected.map { ($0, .init(state: chest)) })
        let perCell = RegionEdit(selection: selection, state: chest, pattern: pattern)
        let result = try BlockFill.changes(in: column(), edit: perCell)
        XCTAssertFalse(expected.isEmpty)
        XCTAssertLessThan(expected.count, 27)
        XCTAssertEqual(Set(objects(result).keys), expected)
    }

    func testStateOnlyPaintKeepsExistingContentsAndForeignTypedFieldsWhileErasingRemovesData() throws {
        let old = try BlockCatalog.resolve("chest")
        let root: NBT = .compound([
            "id": .string("minecraft:chest"), "x": .int(-1), "y": .int(-1), "z": .int(-1),
            "Items": .list(type: 10, [.compound(["Slot": .byte(3), "id": .string("minecraft:diamond"), "count": .int(7)])]),
            "mod:data": .compound(["long": .long(99), "empty": .list(type: 4, []), "short": .short(-2)]),
        ])
        let entity = BlockEntity(position: point, data: root)
        let source = column(old, objects: [BlockEntity(position: point, data: root)])
        let paint = RegionEdit(selection: BlockSelection(point, point), state: try BlockCatalog.resolve("chest[facing=east,waterlogged=true]"), cells: [point])
        let changes = try BlockFill.changes(in: source, edit: paint)
        XCTAssertEqual(changes.first?.removedObjects, [point])
        XCTAssertEqual(changes.first?.addedObjects, [entity])
        XCTAssertEqual(source.blockEntities, [entity])
        let erase = RegionEdit(selection: BlockSelection(point, point), state: .air, cells: [point])
        let removed = try BlockFill.changes(in: source, edit: erase)
        XCTAssertEqual(removed.first?.removedObjects, [point])
        XCTAssertTrue(objects(removed).isEmpty)
    }

    func testExactClipboardPreservesExplicitDataAndDoesNotSynthesizeAbsentOrTransientData() throws {
        for name in ["chest", "moving_piston"] {
            let state = try BlockCatalog.resolve(name)
            for supplied in [false, true] {
                let root: NBT = .compound([
                    "id": .string("mod:explicit"), "x": .int(0), "y": .int(0), "z": .int(0),
                    "mod:long": .long(9), "mod:empty": .list(type: 2, []),
                ])
                let clipboard = BlockClipboard(
                    dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [state], indices: [0],
                    objects: supplied ? [BlockEntity(position: .zero, data: root)] : [])
                let edit = RegionEdit(selection: BlockSelection(point, point), pasting: clipboard)
                let changes = try BlockFill.changes(in: column(), edit: edit)
                if supplied {
                    XCTAssertEqual(changes.first?.addedObjects, [BlockEntity(position: .zero, data: root).moved(to: point)])
                } else {
                    XCTAssertTrue(objects(changes).isEmpty)
                }
            }
        }
        let ordinary = RegionEdit(selection: bounds, state: try BlockCatalog.resolve("stone"))
        XCTAssertTrue(objects(try BlockFill.changes(in: column(), edit: ordinary)).isEmpty)
        let mod = RegionEdit(selection: BlockSelection(point, point), state: BlockState(name: "mod:chest", properties: [:]))
        XCTAssertTrue(objects(try BlockFill.changes(in: column(), edit: mod)).isEmpty)
    }

    func testQuarantineUnknownVersionAndCancellationLeaveTheSourceUntouched() throws {
        let chest = try BlockCatalog.resolve("chest")
        let edit = RegionEdit(selection: BlockSelection(point, point), state: chest, cells: [point])
        for location in [point.vector, nil] {
            var source = column()
            source.quarantined = [
                QuarantinedRecord(
                    column: point.column, folder: "region", path: ["block_entities"], index: 0,
                    payload: Data([1]), reason: "Unknown", position: location)
            ]
            XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit))
            XCTAssertTrue(source.blockEntities.isEmpty)
            XCTAssertEqual(source.sections[-1]?.palette, [.air])
        }
        XCTAssertThrowsError(try BlockFill.changes(in: column(version: 3465), edit: edit))
        let transient = RegionEdit(selection: BlockSelection(point, point), state: try BlockCatalog.resolve("moving_piston"))
        XCTAssertThrowsError(try BlockFill.changes(in: column(), edit: transient))
        XCTAssertThrowsError(try BlockFill.changes(in: column(), edit: edit, check: { throw CancellationError() }))
    }

    func testBulkOrdinaryEditsDoNotValidateUntouchedTransientPaletteStates() throws {
        let stone = try BlockCatalog.resolve("stone")
        let glass = try BlockCatalog.resolve("glass")
        let piston = try BlockCatalog.resolve("moving_piston")
        let other = point + SIMD3(-1, 0, 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[other.index] = 1
        let source = ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [-1: SectionPage(y: -1, palette: [stone, piston], indices: indices)], sourceBytes: 0, fingerprint: 0)
        let cells = Set((0..<4096).map { BlockPosition(x: -16 + $0 % 16, y: -16 + $0 / 256, z: -16 + ($0 / 16) % 16) })
        for masked in [false, true] {
            let edit = RegionEdit(selection: bounds, state: glass, matching: stone, cells: masked ? cells : nil)
            let changes = try BlockFill.changes(in: source, edit: edit)
            let change = try XCTUnwrap(changes.first)
            XCTAssertEqual(change.changedCells.count, 4095)
            XCTAssertEqual(change.page.state(other.x & 15, other.y & 15, other.z & 15), piston)
            XCTAssertEqual(change.page.state(15, 15, 15), glass)
            XCTAssertTrue(change.addedObjects.isEmpty)
            XCTAssertEqual(source.sections[-1]?.state(15, 15, 15), stone)
        }
    }

    func testOpaqueModDataSurvivesStateEditsInBothPathsWithoutANativePaletteEntry() throws {
        let old = BlockState(name: "mod:opaque", properties: ["mode": "old"])
        let target = BlockState(name: old.name, properties: ["mode": "new"])
        let data: NBT = .compound([
            "id": .string("mod:opaque"), "x": .int(-1), "y": .int(-1), "z": .int(-1),
            "mod:typed": .compound(["long": .long(9_007_199_254_740_993), "short": .short(-7), "empty": .list(type: 4, [])]),
        ])
        let object = BlockEntity(position: point, data: data)
        for version in [3465, 3955] {
            let source = column(old, version: version, objects: [object])
            for masked in [false, true] {
                let edit = RegionEdit(selection: bounds, state: target, cells: masked ? [point] : nil)
                let change = try XCTUnwrap(BlockFill.changes(in: source, edit: edit).first)
                XCTAssertEqual(change.changedCells.count, masked ? 1 : 4096)
                XCTAssertEqual(change.addedObjects, [object])
                XCTAssertEqual(change.removedObjects, [point])
                XCTAssertEqual(change.page.state(15, 15, 15), target)
                XCTAssertEqual(source.blockEntities, [object])
                XCTAssertEqual(source.sections[-1]?.state(15, 15, 15), old)
            }
        }
    }
}
