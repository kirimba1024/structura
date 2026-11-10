import Assets
import Document
import Editing
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@MainActor final class AcceptedPreviewHandoffTests: XCTestCase {
    private let point = BlockPosition(x: 1, y: 1, z: 1)
    private let dirt = BlockState(name: "minecraft:dirt", properties: [:])
    private func fixture(previewReady: Bool = true) throws -> (EditingSession, AcceptedPreviewProbe) {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let buffer = try XCTUnwrap(device.makeBuffer(length: 16, options: .storageModeShared))
        let render = RenderPreview(geometry: nil, overlays: nil, origin: point, entities: [], maskedColumns: [], mask: (buffer, 1, point))
        let source = DocumentSource(
            column: ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [BlockState(name: "minecraft:stone", properties: [:])], indices: Array(repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/accepted-preview")) { $0 == source.column.address ? source : nil }
        let probe = AcceptedPreviewProbe()
        let editing = EditingSession(
            document: document, showPreview: { $0 == nil || !previewReady ? nil : render },
            acceptPreview: { _, change, erasing in await probe.accept(change, erasing: erasing) },
            acceptBounds: { _, _, erasing in await probe.acceptBounds(erasing: erasing) }
        ) { change in await probe.changed(change) }
        probe.editing = editing
        editing.exportMaterials = MaterialLibrary(
            textures: ["stone", "dirt"].map { TexturePixels(name: $0, rgba: Array(repeating: 255, count: 1024)) },
            layers: ["stone": 0, "dirt": 1])
        return (editing, probe)
    }
    func testErasePreservesItsIntentWithAndWithoutThePreparedGPUPreview() async throws {
        for ready in [false, true] {
            let (editing, probe) = try fixture(previewReady: ready)
            let selection = editing.selectionRequest
            editing.preview = .edit(RegionEdit(selection: BlockSelection(point, point), state: .air), label: "Erase stroke", brush: true)
            await editing.previewWork.wait()
            editing.apply()
            await editing.waitForAction()
            XCTAssertEqual(probe.removals, [true])
            XCTAssertEqual(editing.selectionRequest, selection)
            let history = await editing.document.history()
            XCTAssertEqual(history.entries.count, 1)
            let value = try await editing.document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(value.state(.zero), BlockState.air)
            await editing.finish()
        }
    }

    func testOnlyTheActualAcceptedCommandIsPublishedBeforeStatusRefresh() async throws {
        let (editing, probe) = try fixture()
        editing.preview = .edit(RegionEdit(selection: BlockSelection(point, point), state: dirt))
        await editing.previewWork.wait()
        let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
        editing.apply()
        await editing.waitForAction()
        XCTAssertEqual(probe.events, ["accepted", "changed"])
        XCTAssertEqual(probe.commands, [try XCTUnwrap(prepared.identifier)])
        XCTAssertEqual(probe.visibleRevisions, [0])
        XCTAssertEqual(editing.documentRevision, 1)
        XCTAssertEqual(probe.changes.map(\.commandID), [prepared.identifier])
        await editing.finish()
    }
    func testUnrelatedImmediateSubmissionDoesNotPublishTheOldVisiblePreview() async throws {
        let (editing, probe) = try fixture()
        editing.preview = .edit(RegionEdit(selection: BlockSelection(point, point), state: dirt))
        await editing.previewWork.wait()
        let other = point + SIMD3(2, 0, 0)
        XCTAssertTrue(editing.submit(.edit(RegionEdit(selection: BlockSelection(other, other), state: dirt)), immediately: true))
        await editing.waitForAction()
        XCTAssertEqual(probe.events, ["changed"])
        XCTAssertTrue(probe.commands.isEmpty)
        let value = try await editing.document.readSelection(BlockSelection(point, other))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")
        XCTAssertEqual(value.state(.init(x: 2, y: 0, z: 0)), dirt)
        await editing.finish()
    }
    func testRepreparedStaleAndNoChangeCommandsNeverPublishAnOldFrame() async throws {
        for stale in [false, true] {
            let (editing, probe) = try fixture()
            let state = stale ? dirt : BlockState(name: "minecraft:stone", properties: [:])
            editing.preview = .edit(RegionEdit(selection: BlockSelection(point, point), state: state))
            await editing.previewWork.wait()
            let prepared = try XCTUnwrap(editing.presentedPreview?.edit)
            if stale {
                let other = point + SIMD3(2, 0, 0)
                _ = try await editing.document.fill(BlockSelection(other, other), with: dirt, id: UUID())
            }
            editing.apply()
            await editing.waitForAction()
            if !stale {
                XCTAssertFalse(editing.canApplyPreview)
                XCTAssertTrue(probe.events.isEmpty)
                XCTAssertFalse(prepared.hasChanges)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
                await editing.finish()
                continue
            }
            XCTAssertEqual(probe.events, ["changed"])
            XCTAssertTrue(probe.commands.isEmpty)
            let change = try XCTUnwrap(probe.changes.first)
            XCTAssertNotEqual(change.commandID, prepared.identifier)
            await editing.finish()
        }
    }
}

@MainActor private final class AcceptedPreviewProbe {
    weak var editing: EditingSession?
    var events: [String] = []
    var commands: [UUID] = []
    var visibleRevisions: [UInt64] = []
    var changes: [DocumentChange] = []
    var removals: [Bool] = []
    func accept(_ change: DocumentChange, erasing: Bool) {
        removals.append(erasing)
        events.append("accepted")
        if let command = change.commandID { commands.append(command) }
        if let editing { visibleRevisions.append(editing.documentRevision) }
    }
    func acceptBounds(erasing: Bool) { removals.append(erasing) }
    func changed(_ change: DocumentChange) {
        events.append("changed")
        changes.append(change)
    }
}
