import AppKit
import Document
import Editing
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class HistoryInspectionTests: XCTestCase {
    func testReadOnlyOperationPreviewFramesWithoutChangingSourceHistoryOrRedo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(first, first), with: glass, id: UUID())
        _ = try await editing.document.fill(BlockSelection(second, second), with: dirt, id: UUID())
        await editing.refreshStatus()
        let entry = try XCTUnwrap(editing.statusModel.history.entries.last)
        editing.undo()
        await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let entity = try XCTUnwrap(column?.entities.first)
        let point = try XCTUnwrap(BlockPosition.containingIfValid(entity.position))
        editing.assignSelection(a: point, b: point, entity: entity)
        await editing.waitForSelection()
        let viewport = MetalViewport(session: session)
        let camera = CameraSnapshot(position: SIMD3(8, 8, -8), forward: SIMD3(0, 0, 1), aspect: 1.6, inputAt: nil)
        let target = try SceneCapture.texture(in: session)
        XCTAssertEqual(viewport.sceneFrame(texture: target, camera: camera).auras.count, 1)
        let before = await editing.document.snapshot()
        let selection = editing.selectionModel.snapshot
        var framed: BlockSelection?
        session.openTools(.history)
        let history = editing.statusModel.history
        XCTAssertTrue(history.entries.contains { $0.commandID == entry.commandID })
        editing.inspectHistory(entry) {
            framed = $0
            session.frameHistory($0)
        }
        await editing.historyInspectionWork.wait()
        let inspected = try XCTUnwrap(editing.historyInspection, editing.historyInspectionDetail)
        XCTAssertEqual(inspected.entry.commandID, entry.commandID)
        XCTAssertEqual(framed, inspected.bounds)
        XCTAssertNotNil(inspected.render)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertTrue(viewport.sceneFrame(texture: target, camera: camera).auras.isEmpty)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        let after = await editing.document.snapshot()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        let host = NSHostingView(rootView: HistoryPanel(editing: editing, maximumRowsHeight: 260).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 400)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Close operation preview · Esc\n") == true })
        session.escapeWorkspace()
        XCTAssertNil(editing.historyInspection)
        XCTAssertNil(editing.inspectedHistoryEntry)
        XCTAssertEqual(editing.statusModel.history, history)
        XCTAssertTrue(viewport.sceneFrame(texture: target, camera: camera).auras.isEmpty)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.cursor, history.cursor + 1)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        session.escapeWorkspace()
        await editing.waitForSelection()
        XCTAssertEqual(viewport.sceneFrame(texture: target, camera: camera).auras.count, 1)
        await session.shutdown()
    }

    func testResizeHasASelectiveUndoReasonAndStillSupportsInspectionAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let bounds = await editing.document.bounds
        let original = try XCTUnwrap(bounds)
        let cell = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await editing.document.fill(BlockSelection(cell, cell), with: glass, id: UUID())
        let revision = await editing.document.revision
        let grown = BlockSelection(original.lower, original.upper + SIMD3(0, 1, 0))
        _ = try await editing.document.resizeStructure(to: grown, revision: revision, trimming: false, id: UUID())
        await editing.refreshStatus()
        session.openTools(.history)
        let historyPanel = await expectSelectiveUndoRestriction(.structureBounds, in: editing)
        let resize = try XCTUnwrap(editing.statusModel.history.entries.last)
        editing.inspectHistory(resize) { _ in }
        await editing.historyInspectionWork.wait()
        let inspected = try XCTUnwrap(editing.historyInspection, editing.historyInspectionDetail)
        XCTAssertEqual(inspected.entry.commandID, resize.commandID)
        XCTAssertTrue(editing.historyInspectionDetail.contains("Bounds only"))
        editing.undo()
        await editing.waitForAction()
        let restored = await editing.document.bounds
        XCTAssertEqual(restored, original)
        let fill = try XCTUnwrap(editing.statusModel.history.entries.first)
        XCTAssertNil(fill.selectiveRestriction)
        editing.undoOnlyHistory(fill)
        await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.selectivelyUndoneActionIDs, [try XCTUnwrap(fill.commandID)])
        let value = try await editing.document.readSelection(BlockSelection(cell, cell))
        XCTAssertEqual(value.state(.zero)?.name, "minecraft:stone")
        withExtendedLifetime(historyPanel) {}
        await session.shutdown()
    }

    func testClosingOrChangingSelectionRejectsLateInspectionAndFraming() async throws {
        let materials = try TestResources.materials()
        for action in 0..<3 {
            let entered = expectation(description: "History upload entered")
            let gate = HistoryUploadGate(entered)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
                DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
            }
            let editing = EditingSession(
                document: document,
                showPreview: { geometry in
                    if geometry != nil { await gate.pause() }
                    return nil
                }
            ) { _ in }
            editing.exportMaterials = materials
            let point = BlockPosition(x: 1, y: 1, z: 1)
            _ = try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:glass", properties: [:]), id: UUID())
            await editing.refreshStatus()
            let entry = try XCTUnwrap(editing.statusModel.history.entries.first)
            let history = editing.statusModel.history
            var frames = 0
            editing.inspectHistory(entry) { _ in frames += 1 }
            let pending = try XCTUnwrap(editing.historyInspectionWork.task)
            await fulfillment(of: [entered], timeout: 5)
            if action == 0 {
                XCTAssertTrue(editing.closeHistoryInspection())
            } else if action == 1 {
                editing.choose(.init(x: 2, y: 1, z: 1), extending: false)
            } else {
                editing.retire()
            }
            await gate.release()
            await pending.value
            XCTAssertNil(editing.historyInspection)
            XCTAssertNil(editing.inspectedHistoryEntry)
            XCTAssertEqual(frames, 0)
            XCTAssertEqual(editing.statusModel.history, history)
            await editing.finish()
        }
    }

    func testSelectingAnotherHistoryRowCancelsPendingAndVisibleInspection() async throws {
        let entered = expectation(description: "History upload entered")
        let gate = HistoryUploadGate(entered)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil { await gate.pause() }
                return nil
            }
        ) { _ in }
        editing.exportMaterials = try TestResources.materials()
        let firstPoint = BlockPosition(x: 1, y: 1, z: 1)
        let secondPoint = BlockPosition(x: 2, y: 1, z: 1)
        let firstBounds = BlockSelection(firstPoint, firstPoint)
        let secondBounds = BlockSelection(secondPoint, secondPoint)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        _ = try await document.fill(firstBounds, with: glass, id: UUID())
        _ = try await document.fill(secondBounds, with: glass, id: UUID())
        await editing.refreshStatus()
        let history = editing.statusModel.history
        let first = try XCTUnwrap(history.entries.first)
        let second = try XCTUnwrap(history.entries.last)
        XCTAssertNotEqual(first.commandID, second.commandID)

        var frames: [BlockSelection] = []
        let host = NSHostingView(rootView: HistoryPanel(editing: editing, maximumRowsHeight: 264).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 390)
        let prefix = "History state 1 · "
        await waitForLayout(host, when: { self.targets(host).contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true } })
        let row = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix(prefix) == true })
        let table = try XCTUnwrap(row.enclosingScrollView?.documentView as? NSTableView)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        let before = await document.snapshot()
        editing.inspectHistory(first) { frames.append($0) }
        let pending = editing.historyInspectionWork.task
        XCTAssertNotNil(pending)
        await fulfillment(of: [entered], timeout: 5)
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        XCTAssertNil(editing.inspectedHistoryEntry)
        await gate.release()
        await pending?.value
        XCTAssertNil(editing.historyInspection)
        XCTAssertTrue(frames.isEmpty)

        editing.inspectHistory(second) { frames.append($0) }
        await editing.historyInspectionWork.wait()
        XCTAssertEqual(editing.historyInspection?.entry.commandID, second.commandID)
        XCTAssertEqual(frames, [secondBounds])
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertNil(editing.inspectedHistoryEntry)
        XCTAssertNil(editing.historyInspection)
        XCTAssertEqual(frames, [secondBounds])
        XCTAssertEqual(editing.statusModel.history, history)
        let after = await document.snapshot()
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        await editing.finish()
    }

    func testSelectiveActionKeepsTheOriginalRowAndShowsTheConflictInHistory() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        let editing = EditingSession(document: document) { _ in }
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        let dirt = BlockState(name: "minecraft:dirt", properties: [:])
        let firstPoint = BlockPosition(x: 1, y: 1, z: 1)
        let secondPoint = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await document.fill(BlockSelection(firstPoint, firstPoint), with: glass, id: UUID())
        _ = try await document.fill(BlockSelection(secondPoint, secondPoint), with: dirt, id: UUID())
        await editing.refreshStatus()
        let first = try XCTUnwrap(editing.statusModel.history.entries.first)

        let host = NSHostingView(rootView: HistoryPanel(editing: editing, maximumRowsHeight: 264).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 390)
        func hints() -> [String] { targets(host).compactMap { $0.accessibilityHelp() } }
        let originalRowPrefix = "History state 1 · "
        await waitForLayout(host, when: { hints().contains { $0.hasPrefix(originalRowPrefix) } })
        let row = try XCTUnwrap(targets(host).first { $0.accessibilityHelp()?.hasPrefix(originalRowPrefix) == true })
        let table = try XCTUnwrap(row.enclosingScrollView?.documentView as? NSTableView)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        editing.undoOnlyHistory(first)
        await editing.waitForAction()
        await waitForLayout(
            host,
            when: {
                hints().contains { $0.hasPrefix("Redo this action only\n") }
                    && hints().contains { $0.hasPrefix(originalRowPrefix) && $0.contains("Selectively undone") }
            })
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(table.numberOfRows, 3)
        let reversed = try await document.column(firstPoint.column)
        XCTAssertEqual(reversed?.sections[0]?.state(1, 1, 1), .air)
        XCTAssertEqual(reversed?.sections[0]?.state(2, 1, 1), dirt)

        _ = try await document.fill(BlockSelection(firstPoint, firstPoint), with: dirt, id: UUID())
        await editing.refreshStatus()
        let before = editing.statusModel.history
        editing.changeOnlyHistory(first, direction: .redo)
        await editing.waitForAction()
        let failure = try XCTUnwrap(editing.statusModel.historyFailure)
        XCTAssertTrue(failure.contains("Cannot redo only this action"))
        XCTAssertTrue(failure.contains("Nothing was changed"))
        XCTAssertEqual(editing.statusModel.history, before)
        await waitForLayout(host, when: { hints().contains(failure) })

        editing.undo()
        await editing.waitForAction()
        editing.changeOnlyHistory(first, direction: .redo)
        await editing.waitForAction()
        await waitForLayout(
            host,
            when: {
                hints().contains { $0.hasPrefix("Undo this action only\n") }
                    && hints().contains { $0.hasPrefix(originalRowPrefix) && !$0.contains("Selectively undone") }
                    && !hints().contains(failure)
            })
        XCTAssertEqual(table.selectedRow, 1)
        XCTAssertEqual(table.numberOfRows, 3)
        let reapplied = try await document.column(firstPoint.column)
        XCTAssertEqual(reapplied?.sections[0]?.state(1, 1, 1), glass)
        XCTAssertEqual(reapplied?.sections[0]?.state(2, 1, 1), dirt)
        await editing.finish()
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }
}

@discardableResult @MainActor func expectSelectiveUndoRestriction(
    _ restriction: HistorySelectiveRestriction, in editing: EditingSession,
    file: StaticString = #filePath, line: UInt = #line
) async -> NSView {
    let history = editing.statusModel.history
    XCTAssertEqual(history.entries.prefix(history.cursor).last?.selectiveRestriction, restriction, file: file, line: line)
    let host = NSHostingView(rootView: HistoryPanel(editing: editing, maximumRowsHeight: 264).hoverHints())
    host.frame = CGRect(x: 0, y: 0, width: 320, height: 390)

    func hints(in view: NSView) -> [String] {
        if let hint = (view as? HoverHintTarget)?.accessibilityHelp() { return [hint] }
        return view.subviews.flatMap { hints(in: $0) }
    }

    let reason = "Unavailable: " + restriction.message(for: .undo)
    await waitForLayout(
        host,
        when: {
            hints(in: host).contains { $0.hasPrefix("Undo this action only\n") && $0.contains(reason) }
        },
        file: file, line: line)
    XCTAssertTrue(
        hints(in: host).contains { $0.hasPrefix("Inspect this action\n") && !$0.contains("Unavailable:") }, file: file, line: line)
    XCTAssertNil(EditorCommand.undo.disabledReason(in: editing), file: file, line: line)
    return host
}

private actor HistoryUploadGate {
    let entered: XCTestExpectation
    private var pending: CheckedContinuation<Void, Never>?
    private var released = false
    init(_ entered: XCTestExpectation) { self.entered = entered }
    func pause() async {
        guard !released else { return }
        entered.fulfill()
        await withCheckedContinuation { pending = $0 }
    }
    func release() {
        released = true
        pending?.resume()
        pending = nil
    }
}
