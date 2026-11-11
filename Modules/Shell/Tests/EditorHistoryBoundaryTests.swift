import AppKit
import Document
import Editing
import Foundation
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EditorHistoryBoundaryTests: XCTestCase {
    func testViewCommandsRemainSeparateWhileAnEditSucceedsFailsOrIsCancelled() async throws {
        for outcome in HistoryTestOutcome.allCases {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let recorder = try XCTUnwrap(session.interactionHistory)
            await settle(session)
            let initial = editing.editHistory.cursor
            let options = session.viewOptions
            let selected = editing.selectionModel.snapshot
            let point = BlockPosition(x: 1, y: 0, z: 1)
            let area = BlockSelection(point, point)
            let source = try Data(contentsOf: fixture.file)
            let gate = HistoryBoundaryGate()
            defer { Task { await gate.release() } }
            let entered = expectation(description: "Edit waits before acceptance")
            editing.perform(selecting: .blocks(area)) { document, id in
                entered.fulfill()
                await gate.wait()
                try Task.checkCancellation()
                if outcome == .failure { throw WorldError.invalid("Injected edit failure") }
                return try await document.fill(area, with: .init(name: "minecraft:glass", properties: [:]), id: id)
            }
            await fulfillment(of: [entered], timeout: 5)
            let menu = ApplicationMenu(session: session)
            recorder.beginGesture()
            try invoke("Face shading", in: menu)
            try invoke("Face shading", in: menu)
            try invoke("Face shading", in: menu)
            recorder.endGesture()
            recorder.flush()
            XCTAssertEqual(editing.editHistory.cursor, initial + 1)
            recorder.beginGesture()
            try invoke("Animate textures", in: menu)
            recorder.endGesture()
            recorder.flush()
            XCTAssertEqual(editing.editHistory.cursor, initial + 2)
            XCTAssertTrue(editing.busy)
            if outcome == .cancelled { editing.cancel() }
            await gate.release()
            await settle(session)
            XCTAssertEqual(editing.editHistory.cursor, initial + (outcome == .success ? 3 : 2))
            XCTAssertEqual(editing.statusModel.isDirty, outcome == .success)
            if outcome == .success {
                editing.undo()
                await settle(session)
                XCTAssertEqual(editing.selectionModel.snapshot, selected)
                XCTAssertFalse(editing.statusModel.isDirty)
            }
            XCTAssertEqual(session.viewOptions.faceShading, !options.faceShading)
            XCTAssertEqual(session.viewOptions.animatedTextures, !options.animatedTextures)
            editing.undo()
            await settle(session)
            XCTAssertEqual(session.viewOptions.animatedTextures, options.animatedTextures)
            XCTAssertEqual(session.viewOptions.faceShading, !options.faceShading)
            editing.undo()
            await settle(session)
            XCTAssertEqual(session.viewOptions, options)
            XCTAssertEqual(editing.editHistory.cursor, initial)
            editing.restoreHistory(to: initial + (outcome == .success ? 3 : 2))
            await settle(session)
            XCTAssertEqual(session.viewOptions.faceShading, !options.faceShading)
            XCTAssertEqual(session.viewOptions.animatedTextures, !options.animatedTextures)
            XCTAssertEqual(editing.statusModel.isDirty, outcome == .success)
            if outcome == .success { XCTAssertEqual(editing.selection, area) }
            XCTAssertEqual(try Data(contentsOf: fixture.file), source)
            await session.shutdown()
        }
    }

    func testViewCommandAfterWorldPublicationDoesNotHideItsSelectionAttachment() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let recorder = try XCTUnwrap(session.interactionHistory)
        await settle(session)
        let before = editing.selectionModel.snapshot
        let options = session.viewOptions
        let area = BlockSelection(.zero, .zero)
        let gate = HistoryBoundaryGate()
        defer { Task { await gate.release() } }
        let accepted = expectation(description: "World command accepted before its editor state")
        editing.perform(selecting: .blocks(area)) { document, id in
            let result = try await document.fill(area, with: .init(name: "minecraft:glass", properties: [:]), id: id)
            accepted.fulfill()
            await gate.wait()
            return result
        }
        await fulfillment(of: [accepted], timeout: 5)
        await editing.refreshStatus()
        let command = try XCTUnwrap(editing.editHistory.currentContentCommand)
        recorder.beginGesture()
        try invoke("Face shading", in: ApplicationMenu(session: session))
        recorder.endGesture()
        recorder.flush()
        XCTAssertEqual(editing.editHistory.currentContentCommand, command)
        await gate.release()
        await settle(session)
        XCTAssertEqual(editing.editHistory.presentation.entries.map(\.label), ["Fill", "View settings"])
        XCTAssertEqual(editing.selection, area)
        editing.undo()
        await settle(session)
        XCTAssertEqual(session.viewOptions, options)
        XCTAssertEqual(editing.selection, area)
        editing.undo()
        await settle(session)
        XCTAssertEqual(editing.selectionModel.snapshot, before)
        XCTAssertFalse(editing.statusModel.isDirty)
        editing.restoreHistory(to: 2)
        await settle(session)
        XCTAssertEqual(editing.selection, area)
        XCTAssertEqual(session.viewOptions.faceShading, !options.faceShading)
        await session.shutdown()
    }

    func testInterruptedMixedTravelKeepsTheCompletedWorldSelectionAndPreviewInBothDirections() async throws {
        for forward in [false, true] {
            for outcome in [HistoryTestOutcome.failure, .cancelled] {
                let fixture = try EditorFeedbackFixture()
                defer { fixture.remove() }
                await fixture.open()
                let session = fixture.session
                let editing = try XCTUnwrap(session.editing)
                let recorder = try XCTUnwrap(session.interactionHistory)
                await settle(session)
                let source = try Data(contentsOf: fixture.file)
                let gate = HistoryBoundaryGate()
                defer { Task { await gate.release() } }
                let entered = expectation(description: "Travel reaches the player after a world step")
                var pause = false
                var player = "B"
                recorder.beginGesture()
                recordHeight(2, in: editing)
                let emptyPreview = editing.previewHistoryState
                let emptySelection = editing.selectionModel.snapshot
                try await fill(1, in: editing)
                editing.selectionModel.selected = EditingSelectionState(a: .init(x: 1, y: 0, z: 1))
                let selected = editing.selectionModel.snapshot
                let area = BlockSelection(.init(x: 3, y: 0, z: 1), .init(x: 3, y: 0, z: 1))
                editing.replacePreview(.edit(RegionEdit(selection: area, state: .air), label: "Pending erase"), accepting: nil)
                await editing.previewWork.wait()
                let preview = editing.previewHistoryState
                try attach(before: emptyPreview, after: preview, selectionBefore: emptySelection, selectionAfter: selected, in: editing)
                editing.editHistory.recordPlayer("Player", identity: "player", before: "A", after: "B", snapshot: { player }) { direction in
                    if pause {
                        pause = false
                        entered.fulfill()
                        await gate.wait()
                        try Task.checkCancellation()
                        throw WorldError.invalid("Injected player failure")
                    }
                    player = direction ? "B" : "A"
                }
                recordHeight(3, in: editing)
                try await fill(2, in: editing)
                editing.selectionModel.selected = EditingSelectionState(a: .init(x: 2, y: 0, z: 1))
                editing.replacePreview(nil, accepting: nil)
                try attach(
                    before: preview, after: editing.previewHistoryState, selectionBefore: selected, selectionAfter: editing.selectionModel.snapshot,
                    in: editing)
                recordHeight(4, in: editing)
                recorder.rebase()
                recorder.endGesture()
                await settle(session)
                XCTAssertEqual(editing.editHistory.cursor, 6)
                if forward {
                    editing.restoreHistory(to: 0)
                    await settle(session)
                    XCTAssertEqual(editing.editHistory.cursor, 0)
                }
                pause = true
                editing.restoreHistory(to: forward ? 6 : 0)
                await fulfillment(of: [entered], timeout: 5)
                let options = session.viewOptions
                try invoke("Face shading", in: ApplicationMenu(session: session), enabled: false)
                XCTAssertEqual(session.viewOptions, options)
                if outcome == .cancelled { editing.cancel() }
                await gate.release()
                await settle(session)
                let stopped = forward ? 2 : 3
                XCTAssertEqual(editing.editHistory.cursor, stopped)
                XCTAssertEqual(editing.statusModel.history.cursor, stopped)
                XCTAssertFalse(editing.busy)
                XCTAssertFalse(editing.editHistory.running)
                XCTAssertTrue(editing.statusModel.message.contains("History stopped at action \(stopped) of 6"), editing.statusModel.message)
                XCTAssertEqual(editing.statusModel.actionError != nil, outcome == .failure)
                XCTAssertTrue(editing.statusModel.canUndo)
                XCTAssertTrue(editing.statusModel.canRedo)
                XCTAssertTrue(editing.statusModel.isDirty)
                XCTAssertEqual(editing.selectionModel.snapshot, selected)
                XCTAssertEqual(editing.previewHistoryState, preview)
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                XCTAssertEqual(editing.brushModel.brushHeight, 2)
                XCTAssertEqual(player, forward ? "A" : "B")
                let world = await editing.document.history()
                XCTAssertEqual(world.cursor, 1)
                let column = try await editing.document.column(ColumnAddress(x: 0, z: 0))
                XCTAssertEqual(column?.sections[0]?.state(1, 0, 1).name, "minecraft:glass")
                XCTAssertEqual(column?.sections[0]?.state(2, 0, 1).name, "minecraft:stone")
                if forward { editing.redo() } else { editing.undo() }
                await settle(session)
                XCTAssertEqual(editing.editHistory.cursor, forward ? 3 : 2)
                if forward { editing.undo() } else { editing.redo() }
                await settle(session)
                XCTAssertEqual(editing.editHistory.cursor, stopped)
                editing.restoreHistory(to: forward ? 6 : 0)
                await settle(session)
                XCTAssertEqual(editing.editHistory.cursor, forward ? 6 : 0, editing.statusModel.message)
                XCTAssertTrue(editing.canNavigateHistory, editing.statusModel.message + " · " + editing.previewDetail)
                editing.restoreHistory(to: forward ? 0 : 6)
                await settle(session)
                XCTAssertEqual(editing.editHistory.cursor, forward ? 0 : 6, editing.statusModel.message)
                XCTAssertEqual(try Data(contentsOf: fixture.file), source)
                await session.shutdown()
            }
        }
    }

    private func recordHeight(_ value: Int, in editing: EditingSession) {
        let previous = editing.brushModel.brushHeight
        editing.brushModel.brushHeight = value
        XCTAssertTrue(
            editing.editHistory.recordEditor([
                EditorHistoryChange(
                    key: "height", label: "Brush height", before: previous, after: value,
                    read: { [weak editing] in editing?.brushModel.brushHeight }, write: { [weak editing] in editing?.brushModel.brushHeight = $0 })
            ]))
    }

    private func fill(_ x: Int, in editing: EditingSession) async throws {
        let point = BlockPosition(x: x, y: 0, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
        await editing.refreshStatus()
    }

    private func attach(
        before: EditorPreviewState, after: EditorPreviewState,
        selectionBefore: EditingSelectionModel.Snapshot, selectionAfter: EditingSelectionModel.Snapshot, in editing: EditingSession
    ) throws {
        XCTAssertTrue(editing.editHistory.recordSelection(before: selectionBefore, after: selectionAfter, restore: editing.selectionModel.restore))
        let command = try XCTUnwrap(editing.editHistory.currentContentCommand)
        XCTAssertTrue(
            editing.editHistory.recordEditorState(
                [
                    EditorHistoryChange(
                        key: "preview", label: "Preview", before: before, after: after, read: { [weak editing] in editing?.previewHistoryState },
                        write: { [weak editing] in editing?.restorePreviewHistory($0) })
                ], for: command))
    }

    private func invoke(_ title: String, in menu: ApplicationMenu, enabled: Bool = true) throws {
        let view = try XCTUnwrap(menu.root.items.first { $0.title == "View" }?.submenu)
        let item = try XCTUnwrap(view.items.first { $0.title == title })
        let validator = try XCTUnwrap(item as? NSMenuItemValidation)
        XCTAssertEqual(validator.validateMenuItem(item), enabled)
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(NSApplication.shared.sendAction(action, to: item.target, from: item))
    }

    private func settle(_ session: DocumentSession) async {
        guard let editing = session.editing else { return }
        await editing.waitForAction()
        await editing.waitForSelection()
        await editing.previewWork.wait()
        for _ in 0..<4 { await Task.yield() }
        session.interactionHistory?.flush()
    }
}

private enum HistoryTestOutcome: CaseIterable, Sendable { case success, failure, cancelled }

private actor HistoryBoundaryGate {
    private var released = false
    private var waiting: CheckedContinuation<Void, Never>?
    func wait() async {
        if !released { await withCheckedContinuation { waiting = $0 } }
    }
    func release() {
        released = true
        waiting?.resume()
        waiting = nil
    }
}
