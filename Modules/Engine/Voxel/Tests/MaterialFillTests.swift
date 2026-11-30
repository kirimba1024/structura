import Formats
import Voxel
import WorldModel
import XCTest

final class MaterialFillTests: XCTestCase {
    private let bounds = BlockSelection(BlockPosition(x: -16, y: -16, z: -16), BlockPosition(x: -1, y: -1, z: -1))

    private func column(_ states: [BlockState], version: Int = 3955, objects: [BlockEntity] = []) -> ChunkColumn {
        ChunkColumn(
            address: bounds.lower.column, dataVersion: version,
            sections: [-1: SectionPage(y: -1, palette: states, indices: (0..<4096).map { UInt16($0 % states.count) })],
            sourceBytes: 0, fingerprint: 0, blockEntities: objects)
    }

    private func edit(_ target: String, source: String, masked: Bool = false) throws -> RegionEdit {
        var edit = RegionEdit(selection: bounds, state: try BlockCatalog.resolve(target), predicate: .name(try BlockState(identifier: source).name))
        edit = try edit.replacingMaterial(with: BlockState(identifier: target))
        if masked { edit = try edit.selecting(bounds, shape: edit.shape, cells: Set((0..<4096).map { position($0) }), thickness: edit.thickness) }
        return edit
    }

    private func position(_ index: Int) -> BlockPosition {
        BlockPosition(x: -16 + index % 16, y: -16 + index / 256, z: -16 + (index / 16) % 16)
    }

    func testMaterialConstructionRejectsConflictingInputsAndKeepsTheOriginalEdit() throws {
        let target = try BlockState(identifier: "glass")
        let pattern = BlockPattern(.init(state: target))
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: [])
        let invalid = [
            RegionEdit(selection: bounds, state: .air),
            RegionEdit(selection: bounds, state: target, pattern: pattern),
            RegionEdit(selection: bounds, pasting: clipboard),
            RegionEdit(selection: bounds, state: target, shape: .shell, clearInside: true),
            RegionEdit(selection: bounds, removingEntities: false),
        ]
        for edit in invalid {
            XCTAssertThrowsError(try edit.replacingMaterial(with: target)) { error in
                XCTAssertTrue(error.localizedDescription.contains("Material replacement uses one target block"))
            }
            XCTAssertNil(edit.materialReplacement)
        }
        let other = bounds.lower + SIMD3(0, 1, 0)
        let paired = try RegionEdit(selection: bounds, state: target, cells: [bounds.lower, other])
            .placingPairs([bounds.lower: other], pattern: pattern)
        XCTAssertThrowsError(try paired.replacingMaterial(with: target)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Paired placement needs a plain Paint stroke"))
        }
        XCTAssertNil(paired.materialReplacement)
    }

    func testMaterialConstructionPreservesExplicitTargetAndRechecksLaterRefinements() throws {
        let target = try BlockState(identifier: "spruce_leaves[persistent=true]")
        let old = try BlockCatalog.resolve("oak_leaves[distance=4,persistent=false,waterlogged=true]")
        let request = try edit(target.identifier, source: "oak_leaves")
        XCTAssertEqual(request.materialReplacement, target)
        let change = try XCTUnwrap(BlockFill.changes(in: column([old]), edit: request).first)
        let replaced = change.page.state(0, 0, 0)
        XCTAssertEqual(replaced.name, "minecraft:spruce_leaves")
        XCTAssertEqual(replaced.properties["distance"], "4")
        XCTAssertEqual(replaced.properties["persistent"], "true")
        XCTAssertEqual(replaced.properties["waterlogged"], "true")
        XCTAssertThrowsError(try request.selecting(bounds, shape: .shell, cells: request.cells, thickness: request.thickness).clearingInside(true))
        XCTAssertEqual(request.shape, .box)
    }

    func testPaletteAndCellPathsPreserveTwentyLeafStatesAndOnlyTheRequestedBlockType() throws {
        let leaves = try (0..<20).map { i in
            try BlockCatalog.resolve("oak_leaves[distance=\(i%7+1),persistent=\(i%2 == 0 ? "true" : "false"),waterlogged=\(i%3 == 0 ? "true" : "false")]")
        }
        let other = try BlockCatalog.resolve("oak_log[axis=z]")
        let source = column(leaves + [other])
        let palette = try XCTUnwrap(BlockFill.changes(in: source, edit: edit("spruce_leaves", source: "oak_leaves")).first)
        let cells = try XCTUnwrap(BlockFill.changes(in: source, edit: edit("spruce_leaves", source: "oak_leaves", masked: true)).first)
        XCTAssertEqual(palette.page, cells.page)
        XCTAssertEqual(palette.changedCells, cells.changedCells)
        for i in 0..<4096 {
            let before = source.sections[-1]!.palette[i % 21]
            let after = palette.page.palette[Int(palette.page.indices[i])]
            XCTAssertEqual(after.name, before == other ? other.name : "minecraft:spruce_leaves")
            XCTAssertEqual(after.properties, before.properties)
            XCTAssertEqual(palette.changedCells.contains(i), before != other)
        }
    }

    func testBothPathsKeepTypedContentsForSignsShulkersAndBanners() throws {
        let messages: NBT = .list(
            type: 8,
            [
                .string(#"{"text":"Привет 🌿"}"#), .string(#"{"text":""}"#), .string(#"{"text":""}"#), .string(#"{"text":""}"#),
            ])
        let cases: [(String, String, [String: NBT])] = [
            (
                "oak_sign[rotation=7]", "spruce_sign",
                ["front_text": .compound(["messages": messages]), "back_text": .compound(["messages": messages]), "is_waxed": .byte(1)]
            ),
            ("oak_hanging_sign[rotation=9]", "spruce_hanging_sign", ["front_text": .compound(["messages": messages])]),
            (
                "red_shulker_box[facing=west]", "blue_shulker_box",
                [
                    "Items": .list(
                        type: 10,
                        [
                            .compound([
                                "Slot": .byte(5), "id": .string("minecraft:diamond"), "count": .int(3),
                                "components": .compound(["mod:component": .short(42), "minecraft:custom_data": .compound(["x": .long(9)])]),
                            ])
                        ])
                ]
            ),
            (
                "white_banner[rotation=11]", "blue_banner",
                [
                    "patterns": .list(
                        type: 10,
                        [
                            .compound([
                                "pattern": .string("minecraft:stripe_bottom"), "color": .string("red"), "mod:pattern": .long(77),
                            ])
                        ])
                ]
            ),
        ]
        for (oldName, target, content) in cases {
            let old = try BlockCatalog.resolve(oldName)
            let point = position(17)
            var fields = content
            fields.merge([
                "id": .string(BlockEntityType.id(for: old)), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z)),
                "mod:foreign": .compound(["short": .short(-4), "empty": .list(type: 4, []), "bytes": .bytes(Data([0, 255]))]),
            ]) { _, value in value }
            let object = BlockEntity(position: point, data: .compound(fields))
            let source = column([old], objects: [object])
            for masked in [false, true] {
                let change = try XCTUnwrap(BlockFill.changes(in: source, edit: edit(target, source: old.name, masked: masked)).first)
                XCTAssertEqual(change.removedObjects, [point])
                XCTAssertEqual(change.addedObjects.filter { $0.position == point }, [object])
                XCTAssertEqual(change.addedObjects.count, 4096)
                for created in change.addedObjects where created.position != point {
                    XCTAssertEqual(created.data["id"], fields["id"])
                    XCTAssertNil(created.data["mod:foreign"])
                    XCTAssertEqual(created.data["x"], .int(Int32(created.position.x)))
                    XCTAssertEqual(created.data["y"], .int(Int32(created.position.y)))
                    XCTAssertEqual(created.data["z"], .int(Int32(created.position.z)))
                }
                let state = change.page.palette[Int(change.page.indices[point.index])]
                XCTAssertEqual(state.name, "minecraft:" + target)
                XCTAssertEqual(state.properties, old.properties)
                XCTAssertEqual(source.blockEntities, [object])
            }
        }
    }

    func testIncompatibleIdsCoordinatesAndDamagedContentsFailInBothPaths() throws {
        let old = try BlockCatalog.resolve("oak_sign")
        let point = position(17)
        let fields: [String: NBT] = ["id": .string("minecraft:sign"), "x": .int(Int32(point.x)), "y": .int(Int32(point.y)), "z": .int(Int32(point.z))]
        let failures: [(String, [String: NBT])] = [
            ("blue_banner", fields),
            ("spruce_sign", fields.merging(["id": .string("mod:sign")]) { _, value in value }),
            ("spruce_sign", fields.merging(["x": .int(0)]) { _, value in value }),
            ("spruce_sign", fields.merging(["front_text": .string("damaged")]) { _, value in value }),
            ("spruce_sign", fields.merging(["front_text": .compound(["messages": .list(type: 3, [.int(1)])])]) { _, value in value }),
            ("spruce_sign", fields.merging(["DataVersion": .int(3700)]) { _, value in value }),
        ]
        for (target, fields) in failures {
            for masked in [false, true] {
                let source = column([old], objects: [BlockEntity(position: point, data: .compound(fields))])
                XCTAssertThrowsError(try BlockFill.changes(in: source, edit: edit(target, source: "oak_sign", masked: masked)))
            }
        }
    }

    func testUnsupportedSchemasAndQuarantinedContentsCannotBeReplaced() throws {
        let old = try BlockCatalog.resolve("oak_leaves[persistent=true]")
        let request = try edit("spruce_leaves", source: "oak_leaves")
        XCTAssertThrowsError(try BlockFill.changes(in: column([old], version: 3465), edit: request))
        let source = column([old])
        let point = position(17)
        for location in [point.vector, nil] {
            let record = QuarantinedRecord(
                column: source.address, folder: "region", path: ["block_entities"], index: 0, payload: Data(),
                reason: "Damaged record", position: location, dataVersion: 3955)
            let quarantined = ChunkColumn(
                address: source.address, dataVersion: source.dataVersion, sections: source.sections,
                sourceBytes: 0, fingerprint: 0, quarantined: [record])
            for masked in [false, true] {
                XCTAssertThrowsError(try BlockFill.changes(in: quarantined, edit: edit("spruce_leaves", source: "oak_leaves", masked: masked)))
            }
        }
    }
}
