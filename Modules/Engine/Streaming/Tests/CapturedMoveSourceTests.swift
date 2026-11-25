import Document
import Formats
import Foundation
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class CapturedMoveSourceTests: XCTestCase {
    func testEvictedSourcesCannotBeRecertifiedAfterExternalChanges() async throws {
        for change in SourceWorld.Change.allCases { try await refused(change, cached: false, prepared: false, immediate: true) }
    }

    func testCachedSourcesAreCheckedOnDiskBeforePreparing() async throws {
        for change in SourceWorld.Change.allCases { try await refused(change, cached: true, prepared: false) }
    }

    func testEvictedSourcesAreCheckedAgainWhenApplying() async throws {
        for change in SourceWorld.Change.allCases { try await refused(change, cached: false, prepared: true) }
    }

    func testCachedSourcesAreCheckedOnDiskWhenApplying() async throws {
        for change in SourceWorld.Change.allCases { try await refused(change, cached: true, prepared: true) }
    }

    func testSelectedPassengerKeepsTheVersionOfItsStorageTree() async throws {
        for cached in [false, true] {
            for prepared in [false, true] { try await refused(.passenger, cached: cached, prepared: prepared, selectedPassenger: true) }
        }
    }

    func testRefusalPreservesUnrelatedDirtyWorkAndHistory() async throws {
        try await refused(.inventory, cached: false, prepared: false, dirty: true)
        try await refused(.inventory, cached: true, prepared: true, dirty: true)
    }

    func testChangeAfterAcceptanceRejectsSaveAndRetainsThePendingEdit() async throws {
        let fixture = try SourceWorld()
        defer { fixture.base.remove() }
        let captured = try await fixture.capture()
        let plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target, source: captured)
        _ = try await fixture.document.edit(plan.edits(), label: "Move", id: UUID())
        let pending = await fixture.document.snapshot()
        try fixture.change(.inventory)
        let disk = try fixture.backing.source(SourceWorld.point.column)?.digest
        do {
            _ = try await fixture.document.save()
            XCTFail("Save accepted a source changed after Move")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        let retained = await fixture.document.snapshot()
        let status = await fixture.document.status()
        let history = await fixture.document.history()
        XCTAssertEqual(retained.stateDigest, pending.stateDigest)
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(history.entries.count, 1)
        XCTAssertEqual(try fixture.backing.source(SourceWorld.point.column)?.digest, disk)
    }

    func testIndependentCopyCanPasteItsOldSnapshotWithoutRemovingNewContents() async throws {
        let fixture = try SourceWorld()
        defer { fixture.base.remove() }
        let captured = try await fixture.capture()
        try fixture.change(.inventory)
        let plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target)
        _ = try await fixture.document.edit(plan.edits(), label: "Paste", id: UUID())
        for phase in 0..<3 {
            if phase == 1 { _ = try await fixture.document.undo(id: UUID()) }
            if phase == 2 { _ = try await fixture.document.redo(id: UUID()) }
            _ = try await fixture.document.save()
            XCTAssertEqual(try fixture.inventory(at: SourceWorld.point)?["Items"]?.items.first?["count"], .int(64))
            XCTAssertEqual(try fixture.inventory(at: SourceWorld.target)?["Items"]?.items.count ?? 0, 0)
        }
    }

    func testReadingDoesNotPinFilesForAnUnrelatedLaterSave() async throws {
        let fixture = try SourceWorld()
        defer { fixture.base.remove() }
        _ = try await fixture.capture()
        try fixture.change(.inventory)
        let point = SaveWorldFixture.distant
        _ = try await fixture.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await fixture.document.save()
        XCTAssertEqual(try fixture.inventory(at: SourceWorld.point)?["Items"]?.items.first?["count"], .int(64))
        XCTAssertEqual(
            try fixture.backing.source(point.column)?.column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), SaveWorldFixture.glass)
    }

    func testUnchangedMoveRotateAndMirrorKeepTypedContentsAndEntityTreesThroughSavedHistory() async throws {
        let transforms: [BlockTransform?] = [nil, .init(axis: .y, mirror: false), .init(axis: .x, mirror: true)]
        for transform in transforms {
            let fixture = try SourceWorld(count: 64)
            defer { fixture.base.remove() }
            let selection = BlockSelection(SourceWorld.point, SourceWorld.point + SIMD3(1, 1, 1))
            let captured = try await fixture.document.readSelection(SelectionRequest(selection: selection))
            var plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target, source: captured)
            if let transform { plan = try plan.transformed(transform) }
            let prepared = try await fixture.document.prepareEdit(plan.edits(), label: "Move")
            let untouched = await fixture.document.status()
            XCTAssertFalse(untouched.isDirty)
            let applied = try await fixture.document.apply(prepared.edit, id: UUID())
            XCTAssertNotNil(applied)
            let moved = plan
            for phase in 0..<3 {
                if phase == 1 { _ = try await fixture.document.undo(id: UUID()) }
                if phase == 2 { _ = try await fixture.document.redo(id: UUID()) }
                _ = try await fixture.document.save()
                if phase == 1 {
                    let restored = try await fixture.document.readSelection(selection)
                    XCTAssertEqual(restored.objects, captured.value.objects)
                    XCTAssertEqual(restored.entities, captured.value.entities)
                } else {
                    let placed = try await fixture.document.readSelection(moved.selection)
                    XCTAssertEqual(placed.objects, moved.clipboard.objects)
                    XCTAssertEqual(placed.entities, moved.clipboard.entities)
                    XCTAssertEqual(placed.indices.map { placed.palette[Int($0)] }, moved.clipboard.indices.map { moved.clipboard.palette[Int($0)] })
                    XCTAssertNil(try fixture.inventory(at: SourceWorld.point))
                }
            }
        }
    }

    func testMemoryChangesAtTheSourceRefuseButUnrelatedChangesAllowMove() async throws {
        for related in [false, true] {
            let fixture = try SourceWorld(count: 64)
            defer { fixture.base.remove() }
            let captured = try await fixture.capture()
            let point = related ? SourceWorld.point : SaveWorldFixture.distant
            _ = try await fixture.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
            let before = await fixture.document.snapshot()
            let plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target, source: captured)
            if related {
                do {
                    _ = try await fixture.document.prepareEdit(plan.edits(), label: "Move")
                    XCTFail("Move accepted a source changed in memory")
                } catch { XCTAssertTrue(error.localizedDescription.contains("captured source changed")) }
                let after = await fixture.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
            } else {
                _ = try await fixture.document.edit(plan.edits(), label: "Move", id: UUID())
                _ = try await fixture.document.save()
                XCTAssertEqual(try fixture.inventory(at: SourceWorld.target)?["Items"]?.items.first?["count"], .int(64))
            }
        }
    }

    func testCaptureCannotRemoveDataFromAnotherDocumentOrWithoutASourceVersion() async throws {
        let fixture = try SourceWorld()
        defer { fixture.base.remove() }
        let captured = try await fixture.capture()
        let other = fixture.base.document()
        let plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target, source: captured)
        do {
            _ = try await other.edit(plan.edits(), label: "Move", id: UUID())
            XCTFail("A foreign document accepted source removal")
        } catch { XCTAssertTrue(error.localizedDescription.contains("captured source changed")) }
        let status = await other.status()
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        let unbound = CapturedSelection(
            revision: captured.revision, value: captured.value, dependencies: captured.dependencies, request: captured.request)
        XCTAssertThrowsError(try PlacementPlan(clipboard: unbound.value, origin: SourceWorld.target, source: unbound).edits())
    }

    private func refused(
        _ change: SourceWorld.Change, cached: Bool, prepared: Bool, selectedPassenger: Bool = false, dirty: Bool = false, immediate: Bool = false
    ) async throws {
        let fixture = try SourceWorld(cached: cached)
        defer { fixture.base.remove() }
        if dirty {
            let point = SaveWorldFixture.distant
            _ = try await fixture.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        }
        let captured = try await fixture.capture(selectedPassenger: selectedPassenger)
        let plan = PlacementPlan(clipboard: captured.value, origin: SourceWorld.target, source: captured, blocks: !selectedPassenger)
        let proposal = prepared ? try await fixture.document.prepareEdit(plan.edits(), label: "Move").edit : nil
        let before = await fixture.document.snapshot()
        let history = await fixture.document.history()
        let original = try await fixture.store.documentSource(SourceWorld.point.column)
        try fixture.change(change)
        let disk = try XCTUnwrap(fixture.backing.source(SourceWorld.point.column))
        XCTAssertNotEqual(disk.digest, original?.digest)
        let reread = try await fixture.store.documentSource(SourceWorld.point.column)
        XCTAssertEqual(reread?.digest == original?.digest, cached)
        let matchesMemory = await fixture.document.matches(captured.dependencies, in: try XCTUnwrap(captured.request).dependencyBounds)
        XCTAssertTrue(matchesMemory)
        do {
            if let proposal {
                _ = try await fixture.document.apply(proposal, id: UUID())
            } else if immediate {
                _ = try await fixture.document.edit(plan.edits(), label: "Move", id: UUID())
            } else {
                _ = try await fixture.document.prepareEdit(plan.edits(), label: "Move")
            }
            XCTFail("Move accepted a different source version")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
        let after = await fixture.document.snapshot()
        let retainedHistory = await fixture.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(retainedHistory.entries.count, history.entries.count)
        let status = await fixture.document.status()
        XCTAssertEqual(status.isDirty, dirty)
        XCTAssertEqual(status.canUndo, dirty)
        XCTAssertFalse(status.busy)
        XCTAssertEqual(try fixture.backing.source(SourceWorld.point.column)?.digest, disk.digest)
    }
}

private struct SourceWorld {
    enum Change: CaseIterable { case inventory, block, passenger }
    static let point = BlockPosition(x: 2, y: 1, z: 2)
    static let target = BlockPosition(x: 20, y: 1, z: 1)
    let base: SaveWorldFixture
    let backing: DocumentPersistence
    let store: WorldStore
    let document: WorldDocument

    init(cached: Bool = false, count: Int = 0) throws {
        let base = try SaveWorldFixture()
        self.base = base
        backing = .world(base.world)
        try Self.writeInventory(count, base: base)
        let store = WorldStore(world: base.world, byteLimit: cached ? 1_048_576 : 0)
        self.store = store
        document = WorldDocument(
            world: base.world, persistence: DocumentPersistence.world(base.world), sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
    }

    func capture(selectedPassenger: Bool = false) async throws -> CapturedSelection {
        if selectedPassenger {
            let column = try await document.column(Self.point.column)
            let passenger = try XCTUnwrap(column?.entities.first { $0.id == "minecraft:chicken" })
            let point = try EntityTree.block(passenger.data)
            return try await document.readSelection(SelectionRequest(selection: BlockSelection(point, point), entity: passenger))
        }
        return try await document.readSelection(SelectionRequest(selection: BlockSelection(Self.point, Self.point)))
    }

    func change(_ change: Change) throws {
        switch change {
        case .inventory: try Self.writeInventory(64, base: base)
        case .block:
            var root = try SaveWorldFixture.fields(base.root())
            var sections = try XCTUnwrap(root["sections"]).items
            var section = try SaveWorldFixture.fields(sections[0])
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[Self.point.index] = 1
            section["block_states"] = AnvilWriter.blockStates(
                SectionPage(y: 0, palette: [.air, SaveWorldFixture.glass], indices: indices))
            sections[0] = .compound(section)
            root["sections"] = .list(type: 10, sections)
            root["block_entities"] = .list(type: 10, [])
            try AnvilWriter.write([Self.point.column: NBTWriter.encode(.compound(root))], to: base.world.appendingPathComponent("region"))
        case .passenger:
            var parent = try SaveWorldFixture.fields(base.parent)
            var child = try SaveWorldFixture.fields(XCTUnwrap(parent["Passengers"]?.items.first))
            child["Foreign"] = .long(9_007_199_254_740_993)
            parent["Passengers"] = .list(type: 10, [.compound(child)])
            let root: NBT = .compound([
                "DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [.compound(parent)]), "test:root": SaveWorldFixture.typed,
            ])
            try AnvilWriter.write([Self.point.column: NBTWriter.encode(root)], to: base.world.appendingPathComponent("entities"))
        }
    }

    func inventory(at point: BlockPosition) throws -> NBT? {
        try backing.source(point.column)?.column.blockEntities.first { $0.position == point }?.data
    }

    private static func writeInventory(_ count: Int, base: SaveWorldFixture) throws {
        var root = try SaveWorldFixture.fields(base.root())
        var record = try SaveWorldFixture.fields(XCTUnwrap(root["block_entities"]?.items.first))
        record["Items"] = .list(
            type: 10,
            count == 0
                ? []
                : [
                    .compound([
                        "Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(Int32(count)),
                        "Foreign": .long(9_007_199_254_740_993),
                    ])
                ])
        root["block_entities"] = .list(type: 10, [.compound(record)])
        try AnvilWriter.write([point.column: NBTWriter.encode(.compound(root))], to: base.world.appendingPathComponent("region"))
    }
}
