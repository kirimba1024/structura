import Document
import Formats
import Synchronization
import Voxel
import WorldModel
import XCTest

final class RegionEditInputTests: XCTestCase {
    private let point = BlockPosition(x: 2, y: 1, z: 1)

    func testPredicateRefinementKeepsExactMatchingUntilExplicitlyCleared() throws {
        let stone = try BlockCatalog.resolve("stone")
        let dirt = try BlockCatalog.resolve("dirt")
        let glass = try BlockCatalog.resolve("glass")
        let other = point + SIMD3(1, 0, 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[other.x + other.z * 16 + other.y * 256] = 1
        let source = ChunkColumn(
            address: point.column, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [stone, dirt], indices: indices)],
            sourceBytes: 0, fingerprint: 0)
        let original = RegionEdit(selection: BlockSelection(point, other), state: glass, matching: stone)
        let filtered = try original.filtered(predicate: .height(point.y...point.y))
        let exact = try XCTUnwrap(BlockFill.changes(in: source, edit: filtered).first)
        XCTAssertEqual(exact.changedCells.count, 1)
        XCTAssertEqual(exact.page.state(point.x, point.y, point.z), glass)
        XCTAssertEqual(exact.page.state(other.x, other.y, other.z), dirt)
        let cleared = try filtered.filtered(matching: nil, predicate: .any)
        let all = try XCTUnwrap(BlockFill.changes(in: source, edit: cleared).first)
        XCTAssertEqual(all.changedCells.count, 2)
        XCTAssertEqual(all.page.state(other.x, other.y, other.z), glass)
        XCTAssertEqual(original.matching, stone)
        XCTAssertEqual(filtered.matching, stone)
    }

    func testCheckedEntityRefinementsRejectConflictingInputsWithoutChangingTheSource() throws {
        let selection = BlockSelection(point, point)
        let replacement = RegionEdit(selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: []))
        XCTAssertThrowsError(try replacement.filtered(predicate: .name("minecraft:stone")))
        XCTAssertThrowsError(try replacement.updatingConnections(true))
        XCTAssertThrowsError(try replacement.settingPattern(pattern()))
        let entityOnly = RegionEdit(selection: selection, patchingEntities: EntityPatch(before: [], after: [], scoped: false))
        XCTAssertThrowsError(try entityOnly.settingPattern(pattern()))
        XCTAssertThrowsError(try entityOnly.filtered(matching: .air, predicate: .any))
        let removal = RegionEdit(selection: selection, removingEntities: true)
        XCTAssertThrowsError(try removal.filtered(predicate: .name("minecraft:stone")))
        XCTAssertNil(replacement.pattern)
        XCTAssertFalse(replacement.updatesConnections)
        XCTAssertFalse(replacement.removeCreatures)
        XCTAssertNil(entityOnly.matching)
        XCTAssertNil(entityOnly.pattern)
        XCTAssertNoThrow(try EditProposal.edit(replacement).validatedEdits())
        XCTAssertNoThrow(try EditProposal.edit(entityOnly).validatedEdits())
        XCTAssertNoThrow(try EditProposal.edit(removal).validatedEdits())
    }

    func testRefinedGeometryRejectsIncompletePairsWithoutChangingTheSource() throws {
        let selection = BlockSelection(point, point)
        let paired = try SurfacePlacement.addingPairs(
            to: RegionEdit(selection: selection, state: BlockCatalog.resolve("red_bed"), cells: [point]))
        XCTAssertThrowsError(try paired.selecting(paired.selection, shape: paired.shape, cells: [point], thickness: paired.thickness))
        XCTAssertThrowsError(try paired.selecting(selection, shape: paired.shape, cells: paired.cells, thickness: paired.thickness))
        XCTAssertThrowsError(try paired.selecting(paired.selection, shape: .hollow, cells: paired.cells, thickness: paired.thickness))
        XCTAssertEqual(paired.cells?.count, 2)
        XCTAssertEqual(paired.shape, .box)
        XCTAssertEqual(paired.pairedPlacement.count, 1)
        XCTAssertNoThrow(try EditProposal.edit(paired).validatedEdits())
    }

    func testGeometryRefinementKeepsMaskClippingThicknessAndBlockInputs() throws {
        let source = try column()
        let stone = try BlockCatalog.resolve("stone")
        let glass = try BlockCatalog.resolve("glass")
        let selection = BlockSelection(point, point + SIMD3(2, 3, 2))
        let above = point + SIMD3(0, 1, 0)
        let higher = point + SIMD3(0, 2, 0)
        let outside = point + SIMD3(3, 0, 0)
        let original = RegionEdit(
            selection: BlockSelection(point, point), state: glass, matching: stone, includeAir: false,
            removeCreatures: true, removeItems: true)
        for thickness in [0, 2] {
            let refined = try original.selecting(selection, shape: .floor, cells: [point, above, higher, outside], thickness: thickness)
                .expandingStructure()
            let changes = try XCTUnwrap(BlockFill.changes(in: source, edit: refined).first)
            let expected = Set((thickness == 0 ? [point] : [point, above]).map(\.index))
            XCTAssertEqual(changes.changedCells, expected)
            XCTAssertEqual(changes.page.state(point.x, point.y, point.z), glass)
            XCTAssertEqual(changes.page.state(higher.x, higher.y, higher.z), stone)
            XCTAssertEqual(changes.page.state(outside.x, outside.y, outside.z), stone)
            XCTAssertEqual(refined.thickness, thickness)
            XCTAssertEqual(refined.matching, stone)
            XCTAssertFalse(refined.includeAir)
            XCTAssertTrue(refined.removeCreatures)
            XCTAssertTrue(refined.removeItems)
            XCTAssertTrue(refined.expandsStructure)
            XCTAssertFalse(try refined.expandingStructure(false).expandsStructure)
            XCTAssertEqual(original.selection, BlockSelection(point, point))
            XCTAssertEqual(original.shape, .box)
            XCTAssertNil(original.cells)
            XCTAssertEqual(original.thickness, 1)
            XCTAssertFalse(original.expandsStructure)
        }
    }

    func testEntityPatchColumnsCannotSilentlyFallOutsideSelection() async throws {
        let selection = BlockSelection(point, point)
        let patch = EntityPatch(before: [], after: [entity("pig")], scoped: false)
        let source = try column()
        for address in [ColumnAddress(x: -1, z: 0), .init(x: 1, z: 0), .init(x: 0, z: -1), .init(x: 0, z: 1)] {
            let foreign = BlockPosition(x: address.x * 16, y: point.y, z: address.z * 16)
            let constructed = RegionEdit(selection: selection, patchingEntities: [address: patch])
            let refined = RegionEdit(selection: selection.union(BlockSelection(foreign, foreign)), patchingEntities: [address: patch])
            XCTAssertThrowsError(try refined.selecting(selection, shape: refined.shape, cells: refined.cells, thickness: refined.thickness))
            XCTAssertNoThrow(try EditProposal.edit(refined).validatedEdits())
            for edit in [constructed, RegionEdit(selection: selection, patchingEntities: patch, in: address)] {
                XCTAssertThrowsError(try EditProposal.edit(edit).validatedEdits())
                for prepareOnly in [true, false] {
                    let reads = Mutex(0)
                    let document = WorldDocument(world: URL(fileURLWithPath: "/foreign-patch-column/" + UUID().uuidString)) { _ in
                        reads.withLock { $0 += 1 }
                        return DocumentSource(column: source, digest: Data([1]))
                    }
                    do {
                        if prepareOnly {
                            _ = try await document.prepareEdit([edit], label: "Foreign patch column")
                        } else {
                            _ = try await document.edit([edit], label: "Foreign patch column", id: UUID())
                        }
                        XCTFail("Accepted a patch outside the selected chunk columns")
                    } catch { XCTAssertTrue(error.localizedDescription.contains("Entity patch columns")) }
                    XCTAssertEqual(reads.withLock { $0 }, 0)
                    let status = await document.status()
                    XCTAssertEqual(status.revision, 0)
                    XCTAssertFalse(status.isDirty)
                    XCTAssertFalse(status.canUndo)
                    XCTAssertFalse(status.busy)
                    let history = await document.history()
                    XCTAssertTrue(history.entries.isEmpty)
                }
            }
        }
    }

    func testEntityPatchColumnsAcceptTheExistingSixtyFourColumnBoundary() throws {
        let selection = BlockSelection(.init(x: -64, y: 1, z: -64), .init(x: 63, y: 1, z: 63))
        let addresses = (-4...3).flatMap { x in (-4...3).map { z in ColumnAddress(x: x, z: z) } }
        let patches = Dictionary(uniqueKeysWithValues: addresses.map { ($0, EntityPatch(before: [], after: [], scoped: false)) })
        let edit = RegionEdit(selection: selection, patchingEntities: patches)
        XCTAssertEqual(patches.count, EditLimits.selectionColumns)
        XCTAssertEqual(try EditProposal.edit(edit).validatedEdits().count, 1)
    }

    func testAutomaticConnectionsRejectConflictingRequestsBeforeReadingTheWorld() async throws {
        let selection = BlockSelection(point, point)
        let stroke = RegionEdit(selection: selection, state: try BlockCatalog.resolve("dirt"), updatesConnections: true)
        let pasted = RegionEdit(selection: selection, pasting: try clipboard())
        XCTAssertThrowsError(try pasted.updatingConnections(true))
        let material = try RegionEdit(selection: selection, state: BlockCatalog.resolve("glass"))
            .replacingMaterial(with: BlockState(identifier: "glass"))
        XCTAssertThrowsError(try material.updatingConnections(true))
        XCTAssertFalse(pasted.updatesConnections)
        XCTAssertFalse(material.updatesConnections)
        let plain = RegionEdit(selection: selection, state: .air)
        let source = try column()
        for edits in [[stroke, plain], [plain, stroke]] {
            for prepareOnly in [true, false] {
                let reads = Mutex(0)
                let document = WorldDocument(world: URL(fileURLWithPath: "/conflicting-connections/" + UUID().uuidString)) { _ in
                    reads.withLock { $0 += 1 }
                    return DocumentSource(column: source, digest: Data([1]))
                }
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit(edits, label: "Conflicting connections")
                    } else {
                        _ = try await document.edit(edits, label: "Conflicting connections", id: UUID())
                    }
                    XCTFail("Accepted automatic connections with conflicting inputs")
                } catch { XCTAssertTrue(error.localizedDescription.contains("Automatic block connections")) }
                XCTAssertEqual(reads.withLock { $0 }, 0)
                let status = await document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                XCTAssertFalse(status.busy)
                let history = await document.history()
                XCTAssertTrue(history.entries.isEmpty)
            }
        }
    }

    func testGlobalAndColumnEntityPatchesKeepTypedDataAndHistorySeparately() async throws {
        for scopedToColumn in [false, true] {
            let root = entity(scopedToColumn ? "pig" : "cow")
            let edit = RegionEdit(
                selection: BlockSelection(point, point), patchingEntities: EntityPatch(before: [], after: [root], scoped: false),
                in: scopedToColumn ? point.column : nil)
            XCTAssertEqual(try EditProposal.edit(edit).validatedEdits().count, 1)
            let source = try column()
            let document = WorldDocument(world: URL(fileURLWithPath: "/one-entity-patch/" + UUID().uuidString)) { _ in
                DocumentSource(column: source, digest: Data([1]))
            }
            let prepared = try await document.prepareEdit([edit], label: "One entity patch")
            _ = try await document.apply(prepared.edit, id: UUID())
            let changed = await document.snapshot()
            XCTAssertEqual(changed.column(source).entities.map(\.data), [root])
            XCTAssertEqual(changed.column(source).sections, source.sections)
            _ = try await document.undo(id: UUID())
            let undone = await document.snapshot()
            XCTAssertTrue(undone.column(source).entities.isEmpty)
            _ = try await document.redo(id: UUID())
            let redone = await document.snapshot()
            XCTAssertEqual(redone.column(source).entities.map(\.data), [root])
        }
    }

    private func entity(_ name: String) -> NBT {
        .compound([
            "id": .string("minecraft:" + name), "Pos": .list(type: 6, [.double(2.5), .double(1), .double(1.5)]),
            "Foreign": .list(type: 4, [.long(9_007_199_254_740_993)]),
        ])
    }

    func testClipboardAndMixtureCannotSilentlyChooseOneSource() throws {
        let clipboard = try clipboard()
        let pattern = try pattern()
        let original = RegionEdit(selection: clipboard.selection(at: point), pasting: clipboard)
        XCTAssertThrowsError(try original.settingPattern(pattern))
        XCTAssertNoThrow(try EditProposal.edit(original).validatedEdits())
        XCTAssertNil(original.pattern)
    }

    func testInvalidLaterPartIsRejectedBeforeAnyColumnReadOrHistoryChange() async throws {
        let pasted = RegionEdit(selection: BlockSelection(point, point + SIMD3(1, 0, 0)), pasting: try clipboard())
        let oversized = RegionEdit(selection: BlockSelection(.zero, .init(x: 127, y: 256, z: 127)), state: .air)
        let tooManyColumns = RegionEdit(selection: BlockSelection(.zero, .init(x: 16 * 64, y: 0, z: 0)), state: .air)
        let outsideRange = RegionEdit(selection: BlockSelection(point, .init(x: point.x, y: 2048, z: point.z)), state: .air)
        let first = point + SIMD3(-1, 0, 0)
        let erase = RegionEdit(selection: BlockSelection(first, first), state: .air)
        let source = try column()
        for (invalid, reason) in [
            (pasted, "clipboard"), (oversized, "editing selection"), (tooManyColumns, "editing selection"), (outsideRange, "Select blocks within"),
        ] {
            XCTAssertThrowsError(try EditProposal.edit(invalid).validatedEdits())
            XCTAssertThrowsError(try invalid.selecting(invalid.selection, shape: invalid.shape, cells: invalid.cells, thickness: invalid.thickness))
            XCTAssertThrowsError(try invalid.updatingConnections(false))
            XCTAssertThrowsError(try invalid.expandingStructure())
            XCTAssertThrowsError(try BlockFill.changes(in: source, edit: invalid))
            for prepareOnly in [true, false] {
                let reads = Mutex(0)
                let document = WorldDocument(world: URL(fileURLWithPath: "/invalid-region-input/" + UUID().uuidString)) { _ in
                    reads.withLock { $0 += 1 }
                    return DocumentSource(column: source, digest: Data([1]))
                }
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit([erase, invalid], label: "Conflicting edit")
                    } else {
                        _ = try await document.edit([erase, invalid], label: "Conflicting edit", id: UUID())
                    }
                    XCTFail("Accepted a conflicting block source")
                } catch { XCTAssertTrue(error.localizedDescription.localizedCaseInsensitiveContains(reason)) }
                XCTAssertEqual(reads.withLock { $0 }, 0)
                let status = await document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                XCTAssertFalse(status.busy)
                let history = await document.history()
                XCTAssertTrue(history.entries.isEmpty)
            }
        }
    }

    func testClipboardFilteringAndMixtureRemainSeparateValidRoutes() throws {
        let source = try column()
        let pasted = RegionEdit(
            selection: BlockSelection(point, point), pasting: try clipboard(), predicate: .name("minecraft:stone"), includeAir: false, cells: [point])
        let mixed = RegionEdit(selection: pasted.selection, state: .air, pattern: try pattern(), cells: [point])
        for (edit, expected) in [(pasted, "minecraft:glass"), (mixed, "minecraft:dirt")] {
            XCTAssertEqual(try EditProposal.edit(edit).validatedEdits().count, 1)
            let change = try XCTUnwrap(BlockFill.changes(in: source, edit: edit).first)
            XCTAssertEqual(change.page.state(point.x, point.y, point.z).name, expected)
            XCTAssertEqual(change.changedCells.count, 1)
        }
    }

    private func clipboard() throws -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [try BlockCatalog.resolve("glass")], indices: [0], objects: [])
    }

    private func pattern() throws -> BlockPattern {
        BlockPattern(entries: [.init(state: try BlockCatalog.resolve("dirt"), weight: 1)], seed: 0)
    }

    private func column() throws -> ChunkColumn {
        ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [try BlockCatalog.resolve("stone")], indices: [UInt16](repeating: 0, count: 4096))],
            sourceBytes: 0, fingerprint: 0)
    }
}
