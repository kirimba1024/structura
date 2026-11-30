import Formats
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Document

final class WallPlacementDocumentTests: XCTestCase {
    private func document(_ states: [BlockPosition: BlockState], version: Int = 3955, bounds: BlockSelection? = nil) -> WorldDocument {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for (address, points) in Dictionary(grouping: states.keys, by: \.column) {
            var sections: [Int: SectionPage] = [:]
            for (y, cells) in Dictionary(grouping: points, by: \.section) {
                var palette = [BlockState.air]
                var indices = [UInt16](repeating: 0, count: 4096)
                for point in cells {
                    palette.append(states[point]!)
                    indices[point.index] = UInt16(palette.count - 1)
                }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        let captured = columns
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/walls-" + UUID().uuidString), bounds: bounds) { address in
            let column = captured[address] ?? ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0)
            return DocumentSource(column: column, digest: Data([1]))
        }
    }

    private func paint(_ identifier: String, at point: BlockPosition) throws -> [RegionEdit] {
        let choice = try SurfacePlacement.choice(identifier)
        let edit = RegionEdit(
            selection: BlockSelection(point, point), state: choice.state,
            pattern: BlockPattern(choice), cells: [point])
        return try EditProposal.edit(edit, brush: true).validatedEdits()
    }

    private func value(_ prepared: DocumentEditPreparation, at point: BlockPosition) throws -> BlockState {
        try XCTUnwrap(prepared.after[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15))
    }

    func testMixedWallsAcrossSignedSeamsAreOnePreviewApplyUndoRedo() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                let first = BlockPosition(x: x, y: -1, z: 5)
                let second = first + BlockDirection.east.vector
                let original = try BlockCatalog.resolve("cobblestone_wall[waterlogged=true]")
                let doc = document([first: original], version: version)
                let prepared = try await doc.prepareEdit(paint("brick_wall", at: second), label: "Paint connected wall", context: [])
                XCTAssertEqual(try value(prepared, at: first).properties["east"], "low")
                XCTAssertEqual(try value(prepared, at: second).properties["west"], "low")
                XCTAssertEqual(try value(prepared, at: first).properties["waterlogged"], "true")
                XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                let untouched = await doc.status()
                XCTAssertFalse(untouched.isDirty)
                _ = try await doc.apply(prepared.edit, id: UUID())
                let history = await doc.history()
                XCTAssertEqual(history.entries.count, 1)
                _ = try await doc.undo(id: UUID())
                let restored = try await doc.column(first.column)
                XCTAssertEqual(restored?.sections[first.section]?.state(first.x & 15, 15, 5), original)
                _ = try await doc.redo(id: UUID())
                let redone = try await doc.column(second.column)
                XCTAssertEqual(redone?.sections, prepared.after[second.column]?.sections)
            }
        }
    }

    func testBlockAboveChangesSideHeightsAndPostThenEraseRestoresTheStraightWall() async throws {
        let point = BlockPosition(x: 15, y: 15, z: 5)
        let above = point + BlockDirection.up.vector
        let original = try BlockCatalog.resolve("cobblestone_wall[north=low,south=low,up=false,waterlogged=true]")
        let doc = document([point: original])
        let prepared = try await doc.prepareEdit(paint("stone", at: above), label: "Cap wall", context: [])
        XCTAssertEqual(try value(prepared, at: point), try BlockCatalog.resolve("cobblestone_wall[north=tall,south=tall,up=false,waterlogged=true]"))
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        _ = try await doc.apply(prepared.edit, id: UUID())
        let erased = try await doc.prepareEdit(paint("air", at: above), label: "Remove cap", context: [])
        XCTAssertEqual(try value(erased, at: point), original)
        _ = try await doc.apply(erased.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        let restored = try await doc.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(15, 15, 5), try value(prepared, at: point))
    }

    func testWallPostChangesCascadeDownwardUsingThePreparedUpperWall() async throws {
        let bottom = BlockPosition(x: 15, y: -1, z: 5)
        let middle = bottom + BlockDirection.up.vector
        let top = middle + BlockDirection.up.vector
        let wall = try BlockCatalog.resolve("cobblestone_wall[north=low,south=low,up=true]")
        let doc = document([bottom: wall, middle: wall, top: try BlockCatalog.resolve("torch")])
        let prepared = try await doc.prepareEdit(paint("air", at: top), label: "Remove post override", context: [])
        for point in [bottom, middle] {
            XCTAssertEqual(try value(prepared, at: point).properties["up"], "false")
            XCTAssertEqual(try value(prepared, at: point).properties["north"], point == bottom ? "tall" : "low")
        }
        XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
        _ = try await doc.apply(prepared.edit, id: UUID())
        _ = try await doc.undo(id: UUID())
        for point in [bottom, middle] {
            let restored = try await doc.column(point.column)
            XCTAssertEqual(restored?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), wall)
        }
    }

    func testChangingAFenceOrPaneAboveTheWallUpdatesItsCapAcrossSignedSeamsInOneAction() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                for name in ["oak_fence", "glass_pane"] {
                    let point = BlockPosition(x: x, y: 15, z: 5)
                    let above = point + BlockDirection.up.vector
                    let east = above + BlockDirection.east.vector
                    let wall = try BlockCatalog.resolve("cobblestone_wall[east=low,west=low,up=true,waterlogged=true]")
                    let cap = try BlockCatalog.resolve(name)
                    let doc = document([point: wall, above: cap], version: version)
                    let prepared = try await doc.prepareEdit(paint("stone", at: east), label: "Connect wall cap", context: [])
                    XCTAssertEqual(try value(prepared, at: above).properties["east"], "true")
                    let raised = try BlockCatalog.resolve("cobblestone_wall[east=tall,west=low,up=true,waterlogged=true]")
                    XCTAssertEqual(try value(prepared, at: point), raised)
                    XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
                    _ = try await doc.apply(prepared.edit, id: UUID())
                    let erased = try await doc.prepareEdit(paint("air", at: east), label: "Disconnect wall cap", context: [])
                    XCTAssertEqual(try value(erased, at: point), wall)
                    _ = try await doc.apply(erased.edit, id: UUID())
                    _ = try await doc.undo(id: UUID())
                    let connected = try await doc.column(point.column)
                    XCTAssertEqual(connected?.sections[point.section]?.state(point.x & 15, 15, 5), raised)
                    _ = try await doc.undo(id: UUID())
                    let original = try await doc.column(point.column)
                    XCTAssertEqual(original?.sections[point.section]?.state(point.x & 15, 15, 5), wall)
                    _ = try await doc.redo(id: UUID())
                    let redone = try await doc.column(point.column)
                    XCTAssertEqual(redone?.sections[point.section]?.state(point.x & 15, 15, 5), raised)
                }
            }
        }
    }

    func testPanesAndWallsConnectToOneAnotherInTheSamePreparedEdit() async throws {
        let first = BlockPosition(x: 15, y: 0, z: 5)
        let second = first + BlockDirection.east.vector
        for (existing, painted) in [("cobblestone_wall", "glass_pane"), ("glass_pane", "cobblestone_wall")] {
            let doc = document([first: try BlockCatalog.resolve(existing)])
            let prepared = try await doc.prepareEdit(paint(painted, at: second), label: "Pane and wall", context: [])
            XCTAssertEqual(try value(prepared, at: first).properties["east"], existing.hasSuffix("_wall") ? "low" : "true")
            XCTAssertEqual(try value(prepared, at: second).properties["west"], painted.hasSuffix("_wall") ? "low" : "true")
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        }
    }

    func testOnlyTouchedHorizontalConnectionsChangeWhileAllNativeHeightsFollowTheCap() async throws {
        let point = BlockPosition(x: -1, y: 0, z: 5)
        let east = point + BlockDirection.east.vector
        let original = try BlockCatalog.resolve("cobblestone_wall[north=none,south=low,west=low,up=true]")
        let stone = try BlockCatalog.resolve("stone")
        let doc = document([point: original, point + BlockDirection.north.vector: stone, point + BlockDirection.up.vector: stone])
        let prepared = try await doc.prepareEdit(paint("stone", at: east), label: "One wall side", context: [])
        let result = try value(prepared, at: point)
        XCTAssertEqual(result.properties["north"], "none")
        for side in ["east", "south", "west"] { XCTAssertEqual(result.properties[side], "tall") }
        XCTAssertEqual(result.properties["up"], "true")
    }

    func testExplicitSidesAndPostWinAndExactFillDoesNotUpdateNeighbours() async throws {
        let point = BlockPosition(x: 1, y: 0, z: 5)
        let east = point + BlockDirection.east.vector
        let wall = try BlockCatalog.resolve("cobblestone_wall")
        let stone = try BlockCatalog.resolve("stone")
        let doc = document([east: wall, point + BlockDirection.up.vector: stone])
        let prepared = try await doc.prepareEdit(paint("brick_wall[east=low,up=false]", at: point), label: "Explicit wall", context: [])
        XCTAssertEqual(try value(prepared, at: point).properties["east"], "low")
        XCTAssertEqual(try value(prepared, at: point).properties["up"], "false")
        XCTAssertEqual(try value(prepared, at: east).properties["west"], "low")
        let exact = document([east: wall])
        let filled = try await exact.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: wall)], label: "Exact Fill", context: [])
        XCTAssertEqual(try value(filled, at: point), wall)
        XCTAssertEqual(try value(filled, at: east), wall)
        XCTAssertEqual(filled.edit.command.changedBlocks, 1)
    }

    func testUnknownOrDynamicCapRefusesBeforeChangingTheDocument() async throws {
        let point = BlockPosition(x: 1, y: 0, z: 5)
        let cap = point + BlockDirection.up.vector
        let ceiling = try BlockCatalog.resolve("stone")
        for above in [
            BlockState.omitted, BlockState(name: "test:cap", properties: [:]), try BlockCatalog.resolve("shulker_box"),
            try BlockCatalog.resolve("pointed_dripstone[vertical_direction=down]"),
        ] {
            let doc = document([cap: above, cap + BlockDirection.up.vector: ceiling])
            do {
                _ = try await doc.prepareEdit(paint("cobblestone_wall", at: point), label: "Unknown cap", context: [])
                XCTFail("Unknown wall cap was guessed: \(above.name)")
            } catch {}
            let status = await doc.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
        }
        let fixed = document([point + BlockDirection.up.vector: .omitted])
        let identifier = "cobblestone_wall[north=none,east=low,south=none,west=none,up=false]"
        let prepared = try await fixed.prepareEdit(paint(identifier, at: point), label: "Explicit wall shape", context: [])
        XCTAssertEqual(try value(prepared, at: point), try BlockCatalog.resolve(identifier))
    }

    func testWallUsesAirAfterDependentBambooIsRemovedInTheSameCommand() async throws {
        let point = BlockPosition(x: 1, y: 0, z: 5)
        let above = point + BlockDirection.up.vector
        let clay = try BlockCatalog.resolve("clay")
        let bamboo = try BlockCatalog.resolve("bamboo")
        let wall = try BlockCatalog.resolve("cobblestone_wall")
        let doc = document([point: clay, above: bamboo])
        let prepared = try await doc.prepareEdit(paint("cobblestone_wall", at: point), label: "Replace bamboo support", context: [])
        XCTAssertEqual(try value(prepared, at: point), wall)
        XCTAssertEqual(try value(prepared, at: above), .air)
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        let untouched = await doc.status()
        XCTAssertFalse(untouched.isDirty)
        _ = try await doc.apply(prepared.edit, id: UUID())
        let history = await doc.history()
        XCTAssertEqual(history.entries.count, 1)
        _ = try await doc.undo(id: UUID())
        let restored = try await doc.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(1, 0, 5), clay)
        XCTAssertEqual(restored?.sections[0]?.state(1, 1, 5), bamboo)
        _ = try await doc.redo(id: UUID())
        let redone = try await doc.column(point.column)
        XCTAssertEqual(redone?.sections[0]?.state(1, 0, 5), wall)
        XCTAssertEqual(redone?.sections[0]?.state(1, 1, 5), .air)
    }

    func testStructureBoundaryAndWaterArePreservedForTheWholeWallStroke() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let bounds = BlockSelection(point, point)
        let doc = document([point: try BlockCatalog.resolve("water")], bounds: bounds)
        let prepared = try await doc.prepareEdit(paint("cobblestone_wall", at: point), label: "Waterlogged local wall", context: [])
        XCTAssertEqual(try value(prepared, at: point), try BlockCatalog.resolve("cobblestone_wall[waterlogged=true]"))
        XCTAssertEqual(prepared.edit.command.columns, [point.column])
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        _ = try await doc.apply(prepared.edit, id: UUID())
        let removed = try await doc.prepareEdit(
            EditProposal.edit(
                RegionEdit(
                    selection: bounds, state: .air,
                    pattern: BlockPattern(.init(state: .air, retainsWater: true))), brush: true
            ).validatedEdits(), label: "Erase wall", context: [])
        XCTAssertEqual(try value(removed, at: point), try BlockCatalog.resolve("water"))
    }
}
