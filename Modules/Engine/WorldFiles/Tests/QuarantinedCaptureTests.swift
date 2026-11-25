import Document
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class QuarantinedCaptureTests: XCTestCase {
    func testCancellingAMaskedCopyBeforeTheReaderReturnsPublishesNothing() async throws {
        let fixture = try CaptureWorld(.none)
        defer { fixture.base.remove() }
        let source = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first))
        let gate = CaptureReadGate(source)
        let document = WorldDocument(world: fixture.base.world, persistence: fixture.backing) { await gate.read($0) }
        let id = UUID()
        let request = SelectionRequest(selection: fixture.selection, cells: [fixture.point])
        let task = Task { try await document.copy(request, id: id) }
        await gate.waitUntilStarted()
        let cancelled = await document.cancel(id)
        XCTAssertTrue(cancelled)
        await gate.release()
        do {
            _ = try await task.value
            XCTFail("Cancelled copy published its captured value")
        } catch { XCTAssertTrue(error is CancellationError) }
        let status = await document.status()
        XCTAssertFalse(status.busy)
        XCTAssertFalse(status.isDirty)
        XCTAssertFalse(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
    }

    func testEverySelectionCaptureRefusesUnreadableChestDataAndKeepsEarlierWork() async throws {
        for fault in [CaptureWorld.Fault.duplicate, .fractional, .unknown] {
            let fixture = try CaptureWorld(fault)
            defer { fixture.base.remove() }
            let document = fixture.base.document()
            _ = try await document.fill(
                BlockSelection(SaveWorldFixture.distant, SaveWorldFixture.distant), with: SaveWorldFixture.glass, id: UUID())
            let before = await document.snapshot()
            let raw = try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first)).column.quarantined
            for mode in 0..<4 {
                do {
                    switch mode {
                    case 0: _ = try await document.readSelection(fixture.selection)
                    case 1: _ = try await document.readSelection(SelectionRequest(selection: fixture.selection))
                    case 2: _ = try await document.copy(fixture.selection, id: UUID())
                    default: _ = try await document.copy(SelectionRequest(selection: fixture.selection), id: UUID())
                    }
                    XCTFail("Incomplete chest capture was accepted: \(fault), \(mode)")
                } catch { XCTAssertTrue(error.localizedDescription.contains("Issues"), error.localizedDescription) }
                let current = await document.snapshot()
                let status = await document.status()
                XCTAssertEqual(current.stateDigest, before.stateDigest)
                XCTAssertTrue(status.isDirty)
                XCTAssertTrue(status.canUndo)
                XCTAssertFalse(status.busy)
                XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
                XCTAssertEqual(try XCTUnwrap(fixture.backing.source(SaveWorldFixture.first)).column.quarantined, raw)
            }
            _ = try await document.save()
            XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
            XCTAssertEqual(try fixture.backing.source(SaveWorldFixture.second)?.column.sections[0]?.state(1, 1, 1), SaveWorldFixture.glass)
        }
    }

    func testKnownOutsideRecordsAndExcludedShapeCellsDoNotBlockHealthyCopies() async throws {
        let fixture = try CaptureWorld(.duplicate)
        defer { fixture.base.remove() }
        let document = fixture.base.document()
        let point = SaveWorldFixture.point
        let healthy = try await document.copy(SelectionRequest(selection: BlockSelection(point, point)), id: UUID())
        XCTAssertEqual(healthy.value.state(.zero)?.name, "minecraft:stone")
        let region = BlockSelection(fixture.point, fixture.point + SIMD3(4, 4, 4))
        let request = SelectionRequest(selection: region, shape: .ellipsoid)
        let copied = try await document.copy(request, id: UUID())
        XCTAssertEqual(copied.value.indices[0], BlockClipboard.omitted)
        XCTAssertTrue(copied.value.objects.isEmpty)
        XCTAssertEqual(copied.value.state(.init(x: 2, y: 2, z: 2))?.name, "minecraft:stone")
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
    }

    func testUnknownPositionDoesNotBlockAnEmptyShapeOrAMaskInAnotherColumn() async throws {
        let fixture = try CaptureWorld(.fractional)
        defer { fixture.base.remove() }
        let document = fixture.base.document()
        let target = BlockPosition(x: 20, y: 1, z: 2)
        let request = SelectionRequest(selection: BlockSelection(fixture.point, target), cells: [target])
        let copied = try await document.copy(request, id: UUID())
        XCTAssertEqual(copied.value.indices.filter { $0 != BlockClipboard.omitted }.count, 1)
        XCTAssertEqual(copied.value.state(target - fixture.point)?.name, "minecraft:stone")
        let empty = try await document.copy(SelectionRequest(selection: fixture.selection, shape: .interior), id: UUID())
        XCTAssertTrue(empty.value.indices.allSatisfy { $0 == BlockClipboard.omitted })
        XCTAssertTrue(empty.value.objects.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
    }

    func testAHealthyChestMoveKeepsAllDiamondsThroughPreviewCancelSaveUndoAndRedo() async throws {
        for target in [BlockPosition(x: 4, y: 1, z: 2), .init(x: 20, y: 1, z: 2)] {
            let fixture = try CaptureWorld(.none)
            defer { fixture.base.remove() }
            let document = fixture.base.document()
            let request = SelectionRequest(selection: fixture.selection)
            let capture = try await document.copy(request, id: UUID())
            let plan = PlacementPlan(clipboard: capture.value, origin: target, source: request)
            _ = try await document.prepareEdit(plan.edits(), label: "Move chest")
            let untouched = await document.status()
            XCTAssertFalse(untouched.isDirty)
            XCTAssertFalse(untouched.canUndo)
            XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
            let prepared = try await document.prepareEdit(plan.edits(), label: "Move chest")
            let change = try await document.apply(prepared.edit, id: UUID())
            XCTAssertNotNil(change)
            XCTAssertEqual(try Data(contentsOf: fixture.file), fixture.original)
            for phase in 0..<3 {
                if phase == 1 { _ = try await document.undo(id: UUID()) }
                if phase == 2 { _ = try await document.redo(id: UUID()) }
                _ = try await document.save()
                let point = phase == 1 ? fixture.point : target
                let source = try XCTUnwrap(fixture.backing.source(point.column))
                let object = try XCTUnwrap(source.column.blockEntities.first { $0.position == point })
                XCTAssertEqual(object.data["Items"]?.items.first?["count"], .int(64))
                XCTAssertEqual(object.data["Items"]?.items.first?["Foreign"], .long(9_007_199_254_740_993))
                XCTAssertEqual(object.data["test:container"], SaveWorldFixture.typed)
                let other = phase == 1 ? target : fixture.point
                XCTAssertFalse(try XCTUnwrap(fixture.backing.source(other.column)).column.blockEntities.contains { $0.position == other })
                let status = await document.status()
                XCTAssertFalse(status.isDirty)
                let history = await document.history()
                XCTAssertEqual(history.entries.count, 1)
            }
        }
    }
}

private actor CaptureReadGate {
    private let source: DocumentSource
    private var started = false
    private var observer: CheckedContinuation<Void, Never>?
    private var pending: CheckedContinuation<Void, Never>?

    init(_ source: DocumentSource) { self.source = source }

    func read(_ address: ColumnAddress) async -> DocumentSource? {
        started = true
        observer?.resume()
        observer = nil
        await withCheckedContinuation { pending = $0 }
        return address == source.column.address ? source : nil
    }

    func waitUntilStarted() async {
        if !started { await withCheckedContinuation { observer = $0 } }
    }

    func release() {
        pending?.resume()
        pending = nil
    }
}

private struct CaptureWorld {
    enum Fault { case none, duplicate, fractional, unknown }
    let base: SaveWorldFixture
    let backing: DocumentPersistence
    let point = BlockPosition(x: 2, y: 1, z: 2)
    var selection: BlockSelection { BlockSelection(point, point) }
    let file: URL
    let original: Data

    init(_ fault: Fault) throws {
        base = try SaveWorldFixture()
        backing = .world(base.world)
        var fields = try SaveWorldFixture.fields(base.root())
        var container = try SaveWorldFixture.fields(XCTUnwrap(fields["block_entities"]?.items.first))
        if fault == .fractional { container["x"] = .double(2.5) }
        if fault == .unknown { container["x"] = .string("Unknown position") }
        container["Items"] = .list(
            type: 10,
            [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond"), "count": .int(64), "Foreign": .long(9_007_199_254_740_993)])])
        let object = NBT.compound(container)
        fields["block_entities"] = .list(type: 10, fault == .duplicate ? [object, object] : [object])
        try AnvilWriter.write([SaveWorldFixture.first: NBTWriter.encode(.compound(fields))], to: base.world.appendingPathComponent("region"))
        file = base.world.appendingPathComponent("region/r.0.0.mca")
        original = try Data(contentsOf: file)
    }
}
