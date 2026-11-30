import AppKit
import DataEditing
import Document
import Editing
import Formats
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IndependentEditingDomainsTests: XCTestCase {
    func testPaintChoiceAndRotationKeepTheCopiedStructureAndPasteUsesItInBothDocuments() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)))
        session.copySelection()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        let origin = editing.clipboardOrigin
        let anchor = editing.clipboardAnchor
        let shared = try XCTUnwrap(session.application.clipboard)
        let bytes = try Data(contentsOf: fixture.file)
        session.choosePalette("minecraft:cow", kind: .entity)
        await session.palettePlacement.wait()
        XCTAssertTrue(editing.isStamping, editing.statusModel.message)
        XCTAssertEqual(editing.paintClipboard?.entities?.first?["id"], .string("minecraft:cow"))
        editing.transformAxis = .y
        editing.transform(mirror: false)
        await editing.waitForAction()
        XCTAssertEqual(editing.clipboard?.objects, copied.objects)
        XCTAssertEqual(editing.clipboard?.indices, copied.indices)
        XCTAssertEqual(editing.clipboard?.entities, copied.entities)
        XCTAssertEqual(editing.clipboardOrigin, origin)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        XCTAssertEqual(session.application.clipboard?.id, shared.id)
        session.pasteClipboard()
        XCTAssertEqual(editing.paintClipboard?.objects, copied.objects)
        XCTAssertEqual(editing.paintClipboard?.indices, copied.indices)
        XCTAssertTrue(editing.placement.blocks)
        XCTAssertTrue(editing.placement.creatures)
        session.showIsolate()
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        room.pasteClipboard()
        let other = try XCTUnwrap(room.editing)
        XCTAssertEqual(other.paintClipboard?.objects, copied.objects)
        XCTAssertEqual(other.paintClipboard?.entities, copied.entities)
        XCTAssertEqual(other.paintClipboard?.indices, copied.indices)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testPasteInputAcceptsItsTransformContentsAndOptionsTogetherThenApplySaveUndoKeepTheSource() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let area = BlockSelection(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6))
        editing.select(area)
        session.copySelection()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        editing.clipboardAnchor = .init(x: 1, y: 1, z: 1)
        let anchor = editing.clipboardAnchor
        session.pasteClipboard()
        editing.setApplyImmediately(false)
        editing.setPlacementCoordinate(.x, to: 12)
        editing.setPlacementCoordinate(.y, to: 1)
        editing.setPlacementCoordinate(.z, to: 1)
        await editing.previewWork.wait()
        let previous = try XCTUnwrap(editing.preview?.placement)
        let acceptedOptions = editing.pasteOptions
        let initialSpacing = editing.placement.spacing
        let before = await editing.document.snapshot()
        var input = editing.pasteOptionsInput()
        input.options.includeAir = false
        input.options.copies = 2
        input.options.step = SIMD3(7, 0, 0)
        input.creatures = false
        input.spacing = 3
        input.transforms = [.init(axis: .y, mirror: false), .init(axis: .x, mirror: true)]
        _ = editing.pasteOptionsInput(reset: true)
        XCTAssertEqual(editing.preview?.placement?.clipboard.objects, previous.clipboard.objects)
        XCTAssertEqual(editing.pasteOptions, acceptedOptions)
        XCTAssertEqual(editing.placement.spacing, initialSpacing)
        XCTAssertTrue(editing.placement.creatures)
        try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget)
        await editing.waitForAction()
        await editing.previewWork.wait()
        let plan = try XCTUnwrap(editing.preview?.placement, editing.statusModel.message)
        XCTAssertEqual(plan.origin, previous.origin)
        XCTAssertEqual(plan.repeatCount, 2)
        XCTAssertEqual(plan.step, input.options.step)
        XCTAssertFalse(plan.includeAir)
        XCTAssertFalse(plan.creatures)
        XCTAssertEqual(editing.placement.spacing, 3)
        XCTAssertEqual(plan.clipboard.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(editing.clipboard?.objects, copied.objects)
        XCTAssertEqual(editing.clipboard?.entities, copied.entities)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        let pending = await editing.document.snapshot()
        XCTAssertEqual(pending.stateDigest, before.stateDigest)
        editing.apply()
        await editing.waitForAction()
        let placed = await editing.document.snapshot()
        let source = try await editing.document.readSelection(area)
        XCTAssertEqual(source.objects, copied.objects)
        XCTAssertEqual(source.entities, copied.entities)
        _ = try await editing.document.save()
        XCTAssertTrue(try StructureFormat.read(fixture.file).objects.contains { $0.position.x >= 12 && $0.data["CustomChest"] == .long(99) })
        editing.undo()
        await editing.waitForAction()
        let undone = await editing.document.snapshot()
        XCTAssertEqual(undone.stateDigest, before.stateDigest)
        editing.redo()
        await editing.waitForAction()
        let redone = await editing.document.snapshot()
        XCTAssertEqual(redone.stateDigest, placed.stateDigest)
        await session.shutdown()
    }

    func testSingleCopyOptionsKeepTheirSpacingAndWorkingAnchorWithoutReplacingCopy() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 6, y: 3, z: 6)))
        editing.copy()
        await editing.waitForAction()
        let copied = try XCTUnwrap(editing.clipboard)
        editing.clipboardAnchor = .init(x: 1, y: 1, z: 1)
        let anchor = editing.clipboardAnchor
        editing.paste(stamping: true)
        var input = editing.pasteOptionsInput()
        input.spacing = 2
        input.transforms = [.init(axis: .y, mirror: false)]
        try editing.preparePasteOptions(input, target: editing.pasteOptionsTarget)
        await editing.waitForAction()
        let stamp = try XCTUnwrap(editing.placement.stamp, editing.statusModel.message)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.placement.spacing, 2)
        XCTAssertEqual(stamp.anchor, BlockTransform(axis: .y, mirror: false).point(anchor, size: copied.size))
        XCTAssertEqual(editing.placement.anchor, stamp.anchor)
        XCTAssertEqual(editing.clipboardAnchor, anchor)
        XCTAssertEqual(editing.clipboard?.objects, copied.objects)
        XCTAssertEqual(editing.clipboard?.entities, copied.entities)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await fixture.session.shutdown()
    }

    func testInvalidOrLatePasteInputKeepsThePreviousPlacementAndCopiedData() async throws {
        for change in ["copy", "close", "input"] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let editing = try XCTUnwrap(fixture.session.editing)
            editing.select(.init(.zero, .init(x: 6, y: 3, z: 6)))
            editing.copy()
            await editing.waitForAction()
            editing.paste(stamping: true)
            let target = editing.pasteOptionsTarget
            var input = editing.pasteOptionsInput()
            input.options.filter = "stone["
            XCTAssertThrowsError(try editing.preparePasteOptions(input, target: target))
            XCTAssertEqual(editing.pasteOptions, PasteOptions())
            input.options.filter = ""
            input.transforms = [.init(axis: .y, mirror: false)]
            let gate = PasteAcceptanceInput(input)
            let began = expectation(description: "Paste preparation held")
            let release = DispatchSemaphore(value: 0)
            defer { release.signal() }
            let holding = Task {
                try await editing.files.run {
                    began.fulfill()
                    release.wait()
                }
            }
            await fulfillment(of: [began], timeout: 5)
            try editing.preparePasteOptions(input, target: target, accept: { gate.open && gate.input == input })
            if change == "copy" { editing.retainClipboard(fixture.value) }
            if change == "close" { gate.open = false }
            if change == "input" { gate.input.spacing = 8 }
            let retained = editing.pasteOptionsTarget
            let copy = editing.clipboard
            let options = editing.pasteOptions
            release.signal()
            try await holding.value
            await editing.waitForAction()
            XCTAssertEqual(editing.pasteOptionsTarget, retained)
            XCTAssertEqual(editing.clipboard?.indices, copy?.indices)
            XCTAssertEqual(editing.clipboard?.objects, copy?.objects)
            XCTAssertEqual(editing.pasteOptions, options)
            XCTAssertNil(editing.preview)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            await fixture.session.shutdown()
        }
    }

    func testRestoreItemsHasOnePlaceInThePlayersInventoryAndNamesItsStorage() async throws {
        let profile = try PlayerSaveScenario(nested: false, rich: true)
        defer { profile.remove() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.players.world = profile.world
        await session.players.loadIfNeeded()
        await session.players.choose(profile.player.id)
        let support = host(PlayerSupportPanel(session: session, players: session.players, id: profile.player.id))
        await waitForLayout(support)
        XCTAssertFalse(hints(support).contains { $0.hasPrefix("Restore") })
        support.rootView = AnyView(EmptyView())
        session.openPlayerDataEditor(tab: .inventory)
        for (key, title) in [("Inventory", "Restore inventory from backup"), ("EnderItems", "Restore Ender chest from backup")] {
            session.updateDataContext(inventoryKey: key)
            let context = try XCTUnwrap(session.dataEditor)
            let form = host(DataWorkspace(session: session, editing: editing, players: session.players, context: context, maximumHeight: 700))
            await waitForLayout(form, when: { self.hints(form).contains { $0.hasPrefix(title + "\n") } })
            XCTAssertEqual(hints(form).filter { $0.hasPrefix("Restore") }.count, 1)
            form.rootView = AnyView(EmptyView())
        }
        XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
        await session.shutdown()
    }

    private func host(_ view: some View) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(view.font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 700)
        return host
    }
    private func hints(_ view: NSView) -> [String] { ([view] + view.subviews.flatMap(descendants)).compactMap { $0.accessibilityHelp() } }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class PasteAcceptanceInput {
    var input: PasteOptionsInput
    var open = true
    init(_ input: PasteOptionsInput) { self.input = input }
}
