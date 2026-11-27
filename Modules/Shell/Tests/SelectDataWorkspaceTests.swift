import AppKit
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

@MainActor final class SelectDataWorkspaceTests: XCTestCase {
    func testSelectPropertiesContainsTheExistingBlockStateFormAndKeepsTypedDataAndUndo() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openIndividual()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        let before = try XCTUnwrap(editing.selectionModel.selectionState)
        XCTAssertEqual(context.target, .block)
        XCTAssertNil(session.toolWorkspace)
        let art = try await NativeCommandTestImages.load().images
        let host = NSHostingView(
            rootView: DataWorkspace(session: session, editing: editing, players: session.players, context: context)
                .environment(\.actionIconImages, art).font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        let window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        await waitForLayout(host, when: { self.descendants(host).contains { $0.accessibilityHelp()?.hasPrefix("Set block state") == true } })
        XCTAssertTrue(descendants(host).contains { $0.accessibilityHelp()?.hasPrefix("Set block state") == true })
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        let bytes = try Data(contentsOf: fixture.file)
        let after = try BlockCatalog.resolve("minecraft:chest[facing=east]")
        editing.previewIndividualState(after, expected: before, at: point, immediately: true)
        await editing.waitForAction()
        let changed = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(changed.state(.zero), after)
        XCTAssertEqual(changed.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.readSelection(BlockSelection(point, point))
        XCTAssertEqual(undone.state(.zero), before)
        XCTAssertEqual(undone.objects.first?.data["CustomChest"], .long(99))
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testSelectedBlockCanBecomeTheExactPaintMaterialAndIsolateOpensWithoutASelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        let state = try XCTUnwrap(editing.selectionModel.selectionState)
        let bytes = try Data(contentsOf: fixture.file)
        session.useSelectedBlockForPainting()
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertEqual(session.paletteTab, .blocks)
        XCTAssertEqual(editing.materialModel.blockIdentifier, state.identifier)
        XCTAssertTrue(editing.brushModel.placeBlocks)
        editing.clear()
        let viewport = MetalViewport(session: session)
        let key = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: "u",
                charactersIgnoringModifiers: "u", isARepeat: false, keyCode: ViewportKey.structure))
        XCTAssertTrue(viewport.handleWorkspaceKey(with: key))
        await session.workshop.waitUntilReady()
        let room = try XCTUnwrap(session.workshop.activeEditor)
        XCTAssertTrue(room.isIsolatedWorkspace)
        XCTAssertNil(room.toolWorkspace)
        XCTAssertNil(room.editing?.selection)
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testEmptyIsolateRetainsTheSourceStructureVersionAndAcceptsItsClipboard() async throws {
        for version in [3953, 3465] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let stone = BlockState(name: "minecraft:stone", properties: [:])
            let value = BlockClipboard(dataVersion: version, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: [])
            try StructureFormat.write(value, to: fixture.file)
            let bytes = try Data(contentsOf: fixture.file)
            await fixture.open()
            let session = fixture.session
            let source = try XCTUnwrap(session.editing)
            XCTAssertNil(source.worldDataVersion)
            XCTAssertEqual(source.structure?.clipboard.dataVersion, version)
            source.choose(.zero, extending: false)
            await source.waitForSelection()
            session.copySelection()
            await source.waitForAction()
            XCTAssertEqual(source.clipboard?.dataVersion, version)
            let revision = source.documentRevision
            let history = source.statusModel.history
            session.showIsolate()
            await session.workshop.waitUntilReady()
            let room = try XCTUnwrap(session.workshop.activeEditor)
            let copy = try XCTUnwrap(room.editing)
            XCTAssertEqual(copy.structure?.clipboard.dataVersion, version)
            XCTAssertEqual(copy.clipboard?.dataVersion, version)
            room.pasteClipboard(usingOptions: true)
            XCTAssertEqual(copy.preview?.placement?.clipboard.dataVersion, version)
            let point = BlockPosition(x: 1, y: 1, z: 1)
            XCTAssertTrue(copy.movePreview(to: point))
            await copy.previewWork.wait()
            copy.apply()
            await copy.waitForAction()
            let placed = try await copy.document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(placed.dataVersion, version)
            XCTAssertEqual(placed.state(.zero), stone)
            XCTAssertEqual(copy.statusModel.history.entries.count, 1)
            copy.undo()
            await copy.waitForAction()
            let undone = try await copy.document.readSelection(BlockSelection(point, point))
            XCTAssertEqual(undone.state(.zero), .air)
            XCTAssertEqual(source.documentRevision, revision)
            XCTAssertEqual(source.statusModel.history, history)
            XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
            await session.shutdown()
        }
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
