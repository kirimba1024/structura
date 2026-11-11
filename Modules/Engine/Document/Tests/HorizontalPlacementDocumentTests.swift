import Formats
import Voxel
import WorldModel
import XCTest

@testable import Document

final class HorizontalPlacementDocumentTests: XCTestCase {
    private func preparedState(_ prepared: DocumentEditPreparation, at point: BlockPosition) throws -> BlockState {
        try XCTUnwrap(prepared.after[point.column]?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15))
    }

    func testAllStairCornersFollowFacingHalfAndMixedMaterialsInPreview() async throws {
        let point = BlockPosition(x: 15, y: -1, z: 5)
        for half in ["bottom", "top"] {
            for facing in BlockDirection.horizontal {
                for (offset, shape) in [(facing, "outer"), (facing.opposite, "inner")] {
                    for (turn, suffix) in [(-1, "left"), (1, "right")] {
                        let neighbour = point + offset.vector
                        let identifier = "stone_stairs[facing=" + facing.rotatedY(turn).rawValue + ",half=" + half + "]"
                        let doc = document([neighbour: try BlockCatalog.resolve(identifier)])
                        let prepared = try await doc.prepareEdit(
                            paint("oak_stairs[facing=" + facing.rawValue + ",half=" + half + "]", at: point), label: "Stair corner", context: [])
                        XCTAssertEqual(try preparedState(prepared, at: point).properties["shape"], shape + "_" + suffix)
                        let status = await doc.status()
                        XCTAssertFalse(status.isDirty)
                    }
                }
            }
        }
    }

    func testErasingTheStairCornerAcrossSignedSeamsIsOneUndoAndPreservesWater() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                let point = BlockPosition(x: x, y: -1, z: 5)
                let neighbour = point + BlockDirection.east.vector
                let original = try BlockCatalog.resolve("oak_stairs[facing=east,shape=outer_left,waterlogged=true]")
                let other = try BlockCatalog.resolve("brick_stairs[facing=north]")
                let doc = document([point: original, neighbour: other], version: version)
                let prepared = try await doc.prepareEdit(paint("air", at: neighbour), label: "Erase stair corner", context: [])
                var expected = original.properties
                expected["shape"] = "straight"
                XCTAssertEqual(try preparedState(prepared, at: point), BlockState(name: original.name, properties: expected))
                XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                _ = try await doc.apply(prepared.edit, id: UUID())
                let history = await doc.history()
                XCTAssertEqual(history.entries.count, 1)
                _ = try await doc.undo(id: UUID())
                let restored = try await doc.column(point.column)
                XCTAssertEqual(restored?.sections[-1]?.state(x & 15, 15, 5), original)
                _ = try await doc.redo(id: UUID())
                let redone = try await doc.column(point.column)
                XCTAssertEqual(redone?.sections[-1]?.state(x & 15, 15, 5).properties["shape"], "straight")
            }
        }
    }

    func testRemovingTheSideBlockerRecomputesTheSavedStairShape() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let blocker = point + BlockDirection.east.vector
        let stair = try BlockCatalog.resolve("oak_stairs[facing=north]")
        let doc = document([point: stair, blocker: stair, point + BlockDirection.north.vector: try BlockCatalog.resolve("brick_stairs[facing=west]")])
        let prepared = try await doc.prepareEdit(paint("air", at: blocker), label: "Remove stair blocker", context: [])
        XCTAssertEqual(try preparedState(prepared, at: point).properties["shape"], "outer_left")
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
    }

    func testStairShapeUpdatesReachFencePaneAndWallBeyondTheStroke() async throws {
        let point = BlockPosition(x: 0, y: -1, z: 0)
        let neighbour = point + BlockDirection.west.vector
        let target = point + BlockDirection.south.vector
        for identifier in ["oak_fence", "glass_pane", "cobblestone_wall"] {
            let original = try BlockCatalog.resolve(identifier + "[waterlogged=true]")
            let doc = document([point: try BlockCatalog.resolve("oak_stairs[facing=north]"), neighbour: original])
            let prepared = try await doc.prepareEdit(paint("brick_stairs[facing=west]", at: target), label: "Stair and support", context: [])
            XCTAssertEqual(try preparedState(prepared, at: point).properties["shape"], "inner_left")
            XCTAssertEqual(try preparedState(prepared, at: neighbour).properties["east"], identifier.hasSuffix("_wall") ? "low" : "true")
            XCTAssertEqual(try preparedState(prepared, at: neighbour).properties["waterlogged"], "true")
            XCTAssertEqual(prepared.edit.command.changedBlocks, 3)
            _ = try await doc.apply(prepared.edit, id: UUID())
            _ = try await doc.undo(id: UUID())
            let restored = try await doc.column(neighbour.column)
            XCTAssertEqual(restored?.sections[-1]?.state(15, 15, 0), original)
        }
    }

    func testExplicitStairShapeAndExactFillKeepTheirSelectedProperties() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let front = point + BlockDirection.north.vector
        let doc = document([front: .omitted])
        let identifier = "oak_stairs[facing=north,shape=inner_right,waterlogged=true]"
        let prepared = try await doc.prepareEdit(paint(identifier, at: point), label: "Explicit stair", context: [])
        XCTAssertEqual(try preparedState(prepared, at: point), try BlockCatalog.resolve(identifier))
        let exact = document([front: try BlockCatalog.resolve("brick_stairs[facing=west]")])
        let state = try BlockCatalog.resolve("oak_stairs[facing=north]")
        let filled = try await exact.prepareEdit([RegionEdit(selection: BlockSelection(point, point), state: state)], label: "Exact Fill", context: [])
        XCTAssertEqual(try preparedState(filled, at: point), state)
        XCTAssertEqual(filled.edit.command.changedBlocks, 1)
    }

    func testUnknownStairNeighbourRefusesWithoutChangingTheDocument() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let front = point + BlockDirection.north.vector
        for unknown in [BlockState.omitted, BlockState(name: "test:unknown", properties: [:])] {
            let doc = document([front: unknown])
            do {
                _ = try await doc.prepareEdit(paint("oak_stairs[facing=north]", at: point), label: "Unknown corner", context: [])
                XCTFail("Unknown neighbour was guessed")
            } catch {}
            let status = await doc.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
        }
    }

    func testStairBoundaryUsesKnownAirAndOppositeHalvesDoNotConnect() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let isolated = document([:], bounds: BlockSelection(point, point))
        let prepared = try await isolated.prepareEdit(paint("oak_stairs[facing=north]", at: point), label: "Local stair", context: [])
        XCTAssertEqual(try preparedState(prepared, at: point).properties["shape"], "straight")
        XCTAssertEqual(prepared.edit.command.columns, [point.column])
        let mixed = document([point + BlockDirection.north.vector: try BlockCatalog.resolve("brick_stairs[facing=west,half=top]")])
        let mismatch = try await mixed.prepareEdit(paint("oak_stairs[facing=north,half=bottom]", at: point), label: "Different half", context: [])
        XCTAssertEqual(try preparedState(mismatch, at: point).properties["shape"], "straight")
    }
    private func document(
        _ states: [BlockPosition: BlockState], version: Int = 3955,
        missing: Set<ColumnAddress> = [], bounds: BlockSelection? = nil, objects: [BlockEntity] = []
    ) -> WorldDocument {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for (address, entries) in Dictionary(grouping: states.keys, by: \.column) {
            var sections: [Int: SectionPage] = [:]
            for (y, points) in Dictionary(grouping: entries, by: \.section) {
                var palette = [BlockState.air]
                var indices = [UInt16](repeating: 0, count: 4096)
                for point in points {
                    palette.append(states[point]!)
                    indices[point.index] = UInt16(palette.count - 1)
                }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            columns[address] = ChunkColumn(
                address: address, dataVersion: version, sections: sections, sourceBytes: 0, fingerprint: 0,
                blockEntities: objects.filter { $0.position.column == address })
        }
        let captured = columns
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/fence-" + UUID().uuidString), bounds: bounds) { address in
            guard !missing.contains(address) else { return nil }
            let column = captured[address] ?? ChunkColumn(address: address, dataVersion: version, sections: [:], sourceBytes: 0, fingerprint: 0)
            return DocumentSource(column: column, digest: Data([1]))
        }
    }

    private func paint(_ identifier: String, at point: BlockPosition) throws -> [RegionEdit] {
        let choice = try SurfacePlacement.choice(identifier)
        let edit = RegionEdit(
            selection: BlockSelection(point, point), state: choice.state,
            pattern: BlockPattern(entries: [choice], seed: 0), cells: [point])
        return try EditProposal.edit(edit, label: "Paint", brush: true).validatedEdits()
    }

    func testShulkerSidesDoNotRefuseNeighbourPaintOrChangeTypedContents() async throws {
        for version in [3700, 3837, 3955] {
            for x in [-1, 15] {
                for name in ["oak_fence", "glass_pane", "iron_bars", "cobblestone_wall"] {
                    let point = BlockPosition(x: x, y: -1, z: 5)
                    let box = point + BlockDirection.east.vector
                    let state = try BlockCatalog.resolve("blue_shulker_box[facing=east]")
                    let object = BlockEntity(
                        position: box,
                        data: .compound([
                            "id": .string("minecraft:shulker_box"), "Items": .list(type: 10, []),
                            "Foreign": .long(9_007_199_254_740_993),
                        ]))
                    let doc = document([box: state], version: version, objects: [object])
                    let prepared = try await doc.prepareEdit(paint(name, at: point), label: "Paint beside shulker", context: [])
                    XCTAssertEqual(try preparedState(prepared, at: point).properties["east"], name.hasSuffix("_wall") ? "none" : "false")
                    XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
                    XCTAssertEqual(prepared.after[box.column]?.blockEntities, [object])
                    _ = try await doc.apply(prepared.edit, id: UUID())
                    _ = try await doc.undo(id: UUID())
                    let undone = try await doc.column(point.column)
                    let contents = try await doc.column(box.column)
                    XCTAssertEqual(undone?.sections[-1]?.state(point.x & 15, 15, 5) ?? .air, .air)
                    XCTAssertEqual(contents?.blockEntities, [object])
                    XCTAssertEqual(contents?.sections[-1]?.state(box.x & 15, 15, 5), state)
                    _ = try await doc.redo(id: UUID())
                    let redone = try await doc.column(point.column)
                    XCTAssertEqual(redone?.sections[-1]?.state(point.x & 15, 15, 5).name, "minecraft:" + name)
                }
            }
        }
    }

    func testNeighbourPaintAndEraseKeepUntouchedSavedSidesAcrossSignedChunkSeams() async throws {
        for version in [3700, 3837, 3955] {
            for identifier in ["oak_fence", "glass_pane", "iron_bars"] {
                for x in [-1, 15] {
                    for erase in [false, true] {
                        let point = BlockPosition(x: x, y: -1, z: 5)
                        let target = point + SIMD3(1, 0, 0)
                        let original = try BlockCatalog.resolve(
                            identifier + "[east=" + (erase ? "true" : "false") + ",north=false,south=false,west=false,waterlogged=true]")
                        let stone = try BlockCatalog.resolve("stone")
                        var states = [point: original]
                        for offset in [SIMD3(0, 0, -1), SIMD3(0, 0, 1), SIMD3(-1, 0, 0)] { states[point + offset] = stone }
                        if erase { states[target] = stone }
                        let doc = document(states, version: version)
                        let edits =
                            erase
                            ? try EditProposal.edit(RegionEdit(selection: BlockSelection(target, target), state: .air, cells: [target]), brush: true)
                                .validatedEdits() : try paint("stone", at: target)
                        let prepared = try await doc.prepareEdit(edits, label: "One neighbour side", context: [point.column, target.column])
                        var expected = original.properties
                        expected["east"] = erase ? "false" : "true"
                        let value = BlockState(name: original.name, properties: expected)
                        XCTAssertEqual(prepared.after[point.column]?.sections[-1]?.state(point.x & 15, 15, 5), value)
                        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
                        let untouched = await doc.status()
                        XCTAssertFalse(untouched.isDirty)
                        _ = try await doc.apply(prepared.edit, id: UUID())
                        let history = await doc.history()
                        XCTAssertEqual(history.entries.count, 1)
                        let applied = try await doc.column(point.column)
                        XCTAssertEqual(applied?.sections[-1]?.state(point.x & 15, 15, 5), value)
                        _ = try await doc.undo(id: UUID())
                        let restored = try await doc.column(point.column)
                        XCTAssertEqual(restored?.sections[-1]?.state(point.x & 15, 15, 5), original)
                        _ = try await doc.redo(id: UUID())
                        let redone = try await doc.column(point.column)
                        XCTAssertEqual(redone?.sections[-1]?.state(point.x & 15, 15, 5), value)
                    }
                }
            }
        }
    }

    func testNeighbourUpdatesAllTouchedSidesButKeepsOtherSidesAndNewPlacementRules() async throws {
        let point = BlockPosition(x: 16, y: 0, z: 5)
        let north = point + SIMD3(0, 0, -1)
        let east = point + SIMD3(1, 0, 0)
        let stone = try BlockCatalog.resolve("stone")
        for identifier in ["oak_fence", "glass_pane", "iron_bars"] {
            let original = try BlockCatalog.resolve(identifier + "[south=false,west=false]")
            let doc = document([point: original, point + SIMD3(0, 0, 1): stone, point + SIMD3(-1, 0, 0): stone])
            let edit = RegionEdit(selection: BlockSelection(north, east), state: stone, cells: [north, east])
            let prepared = try await doc.prepareEdit(EditProposal.edit(edit, brush: true).validatedEdits(), label: "Two touched sides", context: [point.column])
            var expected = original.properties
            expected["north"] = "true"
            expected["east"] = "true"
            XCTAssertEqual(prepared.after[point.column]?.sections[0]?.state(0, 0, 5), BlockState(name: original.name, properties: expected))
            let supports = Dictionary(uniqueKeysWithValues: BlockDirection.horizontal.map { (point + $0.vector, stone) })
            let placed = document(supports)
            let full = try await placed.prepareEdit(paint(identifier, at: point), label: "New placed block", context: [point.column])
            let result = try XCTUnwrap(full.after[point.column]?.sections[0]?.state(0, 0, 5))
            for side in BlockDirection.horizontal { XCTAssertEqual(result.properties[side.rawValue], "true") }
        }
    }

    func testUntouchedUnknownSideIsPreservedWithoutGuessingItsNeighbour() async throws {
        let point = BlockPosition(x: 15, y: 0, z: 0)
        let target = point + SIMD3(1, 0, 0)
        let unknown = (point + SIMD3(0, 0, -1)).column
        for identifier in ["oak_fence", "glass_pane", "iron_bars"] {
            let original = try BlockCatalog.resolve(identifier + "[north=true]")
            let doc = document([point: original], missing: [unknown])
            let prepared = try await doc.prepareEdit(paint("stone", at: target), label: "Known touched side", context: [point.column, target.column])
            var expected = original.properties
            expected["east"] = "true"
            XCTAssertEqual(prepared.after[point.column]?.sections[0]?.state(15, 0, 0), BlockState(name: original.name, properties: expected))
            XCTAssertNil(prepared.edit.sources[unknown])
        }
    }

    func testPaintConnectsBothSidesAcrossNegativeChunkSeamsInOnePreparedUndo() async throws {
        for version in [3700, 3837, 3955] {
            let first = BlockPosition(x: -1, y: -1, z: 3)
            let second = first + SIMD3(1, 0, 0)
            let oak = try BlockCatalog.resolve("oak_fence[waterlogged=true]")
            let document = document([first: oak], version: version)
            let prepared = try await document.prepareEdit(paint("spruce_fence", at: second), label: "Paint fence", context: [first.column, second.column])
            XCTAssertEqual(prepared.after[first.column]?.sections[-1]?.state(15, 15, 3).properties["east"], "true")
            XCTAssertEqual(prepared.after[second.column]?.sections[-1]?.state(0, 15, 3).properties["west"], "true")
            XCTAssertEqual(prepared.after[first.column]?.sections[-1]?.state(15, 15, 3).properties["waterlogged"], "true")
            let untouched = await document.status()
            XCTAssertFalse(untouched.isDirty)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            _ = try await document.apply(prepared.edit, id: UUID())
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            for point in [first, second] {
                let read = try await document.column(point.column)
                let column = try XCTUnwrap(read)
                XCTAssertEqual(column.sections, prepared.after[point.column]?.sections)
            }
            _ = try await document.undo(id: UUID())
            let restoredRead = try await document.column(first.column)
            let restored = try XCTUnwrap(restoredRead)
            XCTAssertEqual(restored.sections[-1]?.state(15, 15, 3), oak)
            _ = try await document.redo(id: UUID())
            let redoneRead = try await document.column(second.column)
            let redone = try XCTUnwrap(redoneRead)
            XCTAssertEqual(redone.sections, prepared.after[second.column]?.sections)
        }
    }

    func testEraseUpdatesTheExistingFenceAndPreservesItsWater() async throws {
        let fence = BlockPosition(x: 15, y: 16, z: 4)
        let support = fence + SIMD3(1, 0, 0)
        let document = document([fence: try BlockCatalog.resolve("oak_fence[east=true,waterlogged=true]"), support: try BlockCatalog.resolve("stone")])
        let edit = RegionEdit(selection: BlockSelection(support, support), state: .air, cells: [support])
        let edits = try EditProposal.edit(edit, label: "Erase", brush: true).validatedEdits()
        let prepared = try await document.prepareEdit(edits, label: "Erase", context: [fence.column, support.column])
        let updated = try XCTUnwrap(prepared.after[fence.column]?.sections[1]?.state(15, 0, 4))
        XCTAssertEqual(updated.properties["east"], "false")
        XCTAssertEqual(updated.properties["waterlogged"], "true")
        XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        _ = try await document.apply(prepared.edit, id: UUID())
        _ = try await document.undo(id: UUID())
        let originalRead = try await document.column(fence.column)
        let original = try XCTUnwrap(originalRead)
        XCTAssertEqual(original.sections[1]?.state(15, 0, 4).properties["east"], "true")
    }

    func testExplicitPaintConnectionsWinAndUnknownNeighboursRefuseAtomically() async throws {
        let first = BlockPosition(x: 15, y: 0, z: 4)
        let second = first + SIMD3(1, 0, 0)
        let oak = try BlockCatalog.resolve("oak_fence")
        let explicit = document([first: oak])
        let prepared = try await explicit.prepareEdit(
            paint("spruce_fence[west=false]", at: second), label: "Explicit fence", context: [first.column, second.column])
        XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(15, 0, 4).properties["east"], "true")
        XCTAssertEqual(prepared.after[second.column]?.sections[0]?.state(0, 0, 4).properties["west"], "false")
        for unknown in [BlockState(name: "test:unknown", properties: [:]), BlockState.omitted] {
            let support = second + SIMD3(0, 0, -1)
            let blocked = document([first: oak, support: unknown])
            do {
                _ = try await blocked.prepareEdit(paint("spruce_fence", at: second), label: "Unknown neighbour")
                XCTFail("Unknown neighbour became air or a guessed support")
            } catch {}
            let status = await blocked.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
        }
        let missing = document([:], missing: [second.column])
        do {
            _ = try await missing.prepareEdit(paint("oak_fence", at: first), label: "Missing neighbour")
            XCTFail("Unavailable neighbour column was guessed")
        } catch {}
        let status = await missing.status()
        XCTAssertFalse(status.isDirty)
    }

    func testStructureBoundaryIsKnownAirAndDoesNotCreateOutsideEdits() async throws {
        let point = BlockPosition(x: 0, y: 0, z: 0)
        let doc = document([:], bounds: BlockSelection(point, point))
        let prepared = try await doc.prepareEdit(paint("oak_fence", at: point), label: "Local fence", context: [point.column])
        XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        XCTAssertEqual(prepared.edit.command.columns, [point.column])
        let value = try XCTUnwrap(prepared.after[point.column]?.sections[0]?.state(0, 0, 0))
        for side in BlockDirection.horizontal { XCTAssertEqual(value.properties[side.rawValue], "false") }
    }

    func testLargeStraightStrokeCountsEachChangedFenceOnce() async throws {
        let first = BlockPosition(x: 1, y: 0, z: 3)
        let last = BlockPosition(x: 64, y: 0, z: 3)
        let choice = try SurfacePlacement.choice("oak_fence")
        let edit = RegionEdit(
            selection: BlockSelection(first, last), state: choice.state,
            pattern: BlockPattern(entries: [choice], seed: 0))
        let doc = document([:])
        let prepared = try await doc.prepareEdit(EditProposal.edit(edit, brush: true).validatedEdits(), label: "Fence line")
        XCTAssertEqual(prepared.edit.command.changedBlocks, 64)
        _ = try await doc.apply(prepared.edit, id: UUID())
        let history = await doc.history()
        XCTAssertEqual(history.entries.count, 1)
        let value = try await doc.readSelection(BlockSelection(first, last))
        for x in 0..<64 {
            let state = try XCTUnwrap(value.state(BlockPosition(x: x, y: 0, z: 0)))
            XCTAssertEqual(state.properties["west"], x == 0 ? "false" : "true")
            XCTAssertEqual(state.properties["east"], x == 63 ? "false" : "true")
        }
    }

    func testSeventeenWideStructuresLoadTheLastInsideNeighbourAtBothSignedSeams() async throws {
        for (lower, painted, existing, direction) in [(0, 15, 16, "east"), (-17, -16, -17, "west")] {
            let first = BlockPosition(x: painted, y: 0, z: 3)
            let second = BlockPosition(x: existing, y: 0, z: 3)
            let bounds = BlockSelection(.init(x: lower, y: 0, z: 0), .init(x: lower + 16, y: 0, z: 7))
            let doc = document([second: try BlockCatalog.resolve("oak_fence")], bounds: bounds)
            let prepared = try await doc.prepareEdit(paint("spruce_fence", at: first), label: "Boundary fence", context: Set(bounds.columns))
            let value = try XCTUnwrap(prepared.after[first.column]?.sections[0]?.state(first.x & 15, 0, 3))
            let neighbour = try XCTUnwrap(prepared.after[second.column]?.sections[0]?.state(second.x & 15, 0, 3))
            XCTAssertEqual(value.properties[direction], "true")
            XCTAssertEqual(neighbour.properties[direction == "east" ? "west" : "east"], "true")
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            _ = try await doc.apply(prepared.edit, id: UUID())
        }
    }

    func testExactFillKeepsSavedConnectionProperties() async throws {
        let first = BlockPosition(x: 1, y: 0, z: 1)
        let second = first + SIMD3(1, 0, 0)
        for identifier in ["oak_fence", "glass_pane", "iron_bars"] {
            let state = try BlockCatalog.resolve(identifier)
            let document = document([first: state])
            let prepared = try await document.prepareEdit(
                [RegionEdit(selection: BlockSelection(second, second), state: state)], label: "Exact Fill", context: [first.column])
            XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(1, 0, 1), state)
            XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(2, 0, 1), state)
            XCTAssertEqual(prepared.edit.command.changedBlocks, 1)
        }
    }

    func testPaintConnectsMixedPanesAcrossChunkSeamsAndEraseRestoresWaterInOneUndo() async throws {
        for version in [3700, 3837, 3955] {
            let first = BlockPosition(x: -1, y: -1, z: 3)
            let second = first + SIMD3(1, 0, 0)
            let pane = try BlockCatalog.resolve("blue_stained_glass_pane[waterlogged=true]")
            let document = document([first: pane], version: version)
            let prepared = try await document.prepareEdit(paint("iron_bars", at: second), label: "Paint bars", context: [first.column, second.column])
            XCTAssertEqual(prepared.after[first.column]?.sections[-1]?.state(15, 15, 3).properties["east"], "true")
            XCTAssertEqual(prepared.after[second.column]?.sections[-1]?.state(0, 15, 3).properties["west"], "true")
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
            _ = try await document.apply(prepared.edit, id: UUID())
            let erase = RegionEdit(
                selection: BlockSelection(first, first), state: .air,
                pattern: BlockPattern(entries: [.init(state: .air, weight: 1, retainsWater: true)], seed: 0), cells: [first])
            let removed = try await document.prepareEdit(
                EditProposal.edit(erase, brush: true).validatedEdits(), label: "Erase pane", context: [first.column, second.column])
            XCTAssertEqual(removed.after[first.column]?.sections[-1]?.state(15, 15, 3).name, "minecraft:water")
            XCTAssertEqual(removed.after[second.column]?.sections[-1]?.state(0, 15, 3).properties["west"], "false")
            XCTAssertEqual(removed.edit.command.changedBlocks, 2)
            _ = try await document.apply(removed.edit, id: UUID())
            _ = try await document.undo(id: UUID())
            let restored = try await document.column(first.column)
            XCTAssertEqual(restored?.sections, prepared.after[first.column]?.sections)
            _ = try await document.redo(id: UUID())
            let redone = try await document.column(second.column)
            XCTAssertEqual(redone?.sections, removed.after[second.column]?.sections)
        }
    }

    func testPaneExplicitPropertiesWinAndUnknownNeighboursRefuseTheWholeStroke() async throws {
        let first = BlockPosition(x: 15, y: 0, z: 4)
        let second = first + SIMD3(1, 0, 0)
        let pane = try BlockCatalog.resolve("glass_pane[waterlogged=true]")
        let doc = document([first: pane])
        let prepared = try await doc.prepareEdit(paint("iron_bars[west=false]", at: second), label: "Explicit bars", context: [first.column, second.column])
        XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(15, 0, 4).properties["east"], "true")
        XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(15, 0, 4).properties["waterlogged"], "true")
        XCTAssertEqual(prepared.after[second.column]?.sections[0]?.state(0, 0, 4).properties["west"], "false")
        for unknown in [BlockState(name: "test:unknown", properties: [:]), BlockState.omitted, try BlockCatalog.resolve("moving_piston")] {
            let blocked = document([first: pane, second + SIMD3(0, 0, -1): unknown])
            do {
                _ = try await blocked.prepareEdit(paint("iron_bars", at: second), label: "Unknown neighbour")
                XCTFail("A pane connection was guessed")
            } catch { XCTAssertTrue(error.localizedDescription.contains("connection"), error.localizedDescription) }
            let status = await blocked.status()
            XCTAssertFalse(status.isDirty)
            XCTAssertFalse(status.canUndo)
            let read = try await blocked.column(first.column)
            XCTAssertEqual(read?.sections[0]?.state(15, 0, 4), pane)
        }
        let missing = document([first: pane], missing: [second.column])
        do {
            _ = try await missing.prepareEdit(paint("iron_bars", at: first), label: "Missing neighbour")
            XCTFail("An unavailable pane neighbour became air")
        } catch {}
        let status = await missing.status()
        XCTAssertFalse(status.isDirty)
    }

    func testPaneStructureEdgesStayLocalAndLoadInsideNeighboursAtBothSignedSeams() async throws {
        let origin = BlockPosition.zero
        let local = document([:], bounds: BlockSelection(origin, origin))
        let placed = try await local.prepareEdit(paint("iron_bars", at: origin), label: "Local bars", context: [origin.column])
        XCTAssertEqual(placed.edit.command.columns, [origin.column])
        let state = try XCTUnwrap(placed.after[origin.column]?.sections[0]?.state(0, 0, 0))
        for side in BlockDirection.horizontal { XCTAssertEqual(state.properties[side.rawValue], "false") }
        for (lower, painted, existing, direction) in [(0, 15, 16, "east"), (-17, -16, -17, "west")] {
            let first = BlockPosition(x: painted, y: 0, z: 3)
            let second = BlockPosition(x: existing, y: 0, z: 3)
            let bounds = BlockSelection(.init(x: lower, y: 0, z: 0), .init(x: lower + 16, y: 0, z: 7))
            let doc = document([second: try BlockCatalog.resolve("glass_pane")], bounds: bounds)
            let prepared = try await doc.prepareEdit(paint("iron_bars", at: first), label: "Boundary pane", context: Set(bounds.columns))
            XCTAssertEqual(prepared.after[first.column]?.sections[0]?.state(first.x & 15, 0, 3).properties[direction], "true")
            XCTAssertEqual(prepared.after[second.column]?.sections[0]?.state(second.x & 15, 0, 3).properties[direction == "east" ? "west" : "east"], "true")
            XCTAssertEqual(prepared.edit.command.changedBlocks, 2)
        }
    }
}
