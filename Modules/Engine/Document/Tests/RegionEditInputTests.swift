import Document
import Formats
import Synchronization
import Voxel
import WorldModel
import XCTest

final class RegionEditInputTests: XCTestCase {
    private let point = BlockPosition(x: 2, y: 1, z: 1)

    func testRefinedEntityReplacementAndIncompletePairsFailBeforeSourceReads() async throws {
        let selection = BlockSelection(point, point)
        let replacement = RegionEdit(selection: selection, replacingEntities: RegionEntityReplacement(dataVersion: 3955, roots: []))
        var filtered = replacement
        filtered.predicate = .name("minecraft:stone")
        var shaped = replacement
        shaped.updatesConnections = true
        var removal = replacement
        removal.removeCreatures = true
        var paired = try SurfacePlacement.addingPairs(
            to: RegionEdit(selection: selection, state: BlockCatalog.resolve("red_bed"), cells: [point]))
        paired.cells = [point]
        var outside = paired
        outside.selection = selection
        var entityOnly = RegionEdit(selection: selection, patchingEntities: EntityPatch(before: [], after: [], scoped: false))
        entityOnly.pattern = try pattern()
        var entityFilter = RegionEdit(selection: selection, removingEntities: true)
        entityFilter.predicate = .name("minecraft:stone")
        var entityMatch = RegionEdit(selection: selection, patchingEntities: EntityPatch(before: [], after: [], scoped: false))
        entityMatch.matching = .air
        let source = try column()
        for invalid in [filtered, shaped, removal, paired, outside, entityOnly, entityFilter, entityMatch] {
            XCTAssertThrowsError(try EditProposal.edit(invalid).validatedEdits())
            for prepareOnly in [true, false] {
                let reads = Mutex(0)
                let document = WorldDocument(world: URL(fileURLWithPath: "/invalid-refined-edit/" + UUID().uuidString)) { _ in
                    reads.withLock { $0 += 1 }
                    return DocumentSource(column: source, digest: Data([1]))
                }
                do {
                    if prepareOnly {
                        _ = try await document.prepareEdit([invalid], label: "Invalid refined edit")
                    } else {
                        _ = try await document.edit([invalid], label: "Invalid refined edit", id: UUID())
                    }
                    XCTFail("Accepted conflicting refinements")
                } catch { XCTAssertTrue(error is WorldError) }
                XCTAssertEqual(reads.withLock { $0 }, 0)
                let status = await document.status()
                XCTAssertEqual(status.revision, 0)
                XCTAssertFalse(status.isDirty)
                XCTAssertFalse(status.canUndo)
                XCTAssertFalse(status.busy)
            }
        }
    }

    func testEntityPatchColumnsCannotSilentlyFallOutsideSelection() async throws {
        let selection = BlockSelection(point, point)
        let patch = EntityPatch(before: [], after: [entity("pig")], scoped: false)
        let source = try column()
        for address in [ColumnAddress(x: -1, z: 0), .init(x: 1, z: 0), .init(x: 0, z: -1), .init(x: 0, z: 1)] {
            let foreign = BlockPosition(x: address.x * 16, y: point.y, z: address.z * 16)
            let constructed = RegionEdit(selection: selection, patchingEntities: [address: patch])
            var refined = RegionEdit(selection: selection.union(BlockSelection(foreign, foreign)), patchingEntities: [address: patch])
            refined.selection = selection
            for edit in [constructed, refined] {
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
        var stroke = RegionEdit(selection: selection, state: try BlockCatalog.resolve("dirt"))
        stroke.updatesConnections = true
        var pasted = RegionEdit(selection: selection, pasting: try clipboard())
        pasted.updatesConnections = true
        var material = try RegionEdit(selection: selection, state: BlockCatalog.resolve("glass"))
            .replacingMaterial(with: BlockState(identifier: "glass"))
        material.updatesConnections = true
        let plain = RegionEdit(selection: selection, state: .air)
        let source = try column()
        for edits in [[stroke, plain], [plain, stroke], [pasted], [material]] {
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
        var refined = original
        refined.pattern = pattern
        XCTAssertThrowsError(try EditProposal.edit(refined).validatedEdits())
        XCTAssertThrowsError(try BlockFill.changes(in: column(), edit: refined))
        XCTAssertNil(original.pattern)
    }

    func testInvalidLaterPartIsRejectedBeforeAnyColumnReadOrHistoryChange() async throws {
        var pasted = RegionEdit(selection: BlockSelection(point, point), pasting: try clipboard())
        pasted.pattern = try pattern()
        var material = try RegionEdit(selection: pasted.selection, state: BlockCatalog.resolve("glass"))
            .replacingMaterial(with: BlockState(identifier: "glass"))
        material.pattern = try pattern()
        var paired = try SurfacePlacement.addingPairs(
            to: RegionEdit(selection: pasted.selection, state: BlockCatalog.resolve("red_bed"), cells: [point]))
        paired.shape = .hollow
        let first = point + SIMD3(-1, 0, 0)
        let erase = RegionEdit(selection: BlockSelection(first, first), state: .air)
        let source = try column()
        for (invalid, reason) in [(pasted, "clipboard"), (material, "Material replacement"), (paired, "Paired placement")] {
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
