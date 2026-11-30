import AppKit
import Editing
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionBoundsInputTests: XCTestCase {
    func testReturningTheSameCornerKeepsTheSurfaceMaskUsedByInfoCopyAndDelete() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let stone = try BlockCatalog.resolve("stone")
        let value = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 4), palette: [stone], indices: [UInt32](repeating: 0, count: 64), objects: [])
        try StructureFormat.write(value, to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let area = value.selection(at: .zero)
        editing.select(area)
        XCTAssertEqual(editing.selectionIdentity?.kind, "Structure")
        editing.selectSurface()
        await editing.waitForAction()
        let mask = try XCTUnwrap(editing.selectedCells)
        let version = editing.selectionModel.targetVersion
        XCTAssertEqual(mask.count, 16)

        let input = BoundsInputFixture(editing: editing)
        defer { input.close() }
        await input.layout()
        for corner in ["Corner A · X", "Corner B · X"] {
            let editor = try await input.focus(corner)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await input.layout()
            XCTAssertEqual(editing.selectedCells, mask)
            XCTAssertEqual(editing.selectionModel.targetVersion, version)
        }

        for (shape, count) in [(SelectionShape.box, 16), (.floor, 0), (.box, 16)] {
            editing.selectionModel.shape = shape
            XCTAssertEqual(editing.selectionModel.maskedCellCount, count)
            XCTAssertEqual(editing.selectionIdentity?.kind, "Structure region")
            XCTAssertTrue(editing.selectionIdentity?.detail.contains("\(shape.rawValue) · \(count) selected cells") == true)
            editing.copy()
            await editing.waitForAction()
            XCTAssertEqual(editing.clipboard?.positions(at: area.lower).count, count)
        }
        editing.setApplyImmediately(true)
        editing.deleteSelection()
        await editing.waitForAction()
        let deleted = try await editing.document.readSelection(area)
        XCTAssertEqual(deleted.state(.init(x: 0, y: 3, z: 0)), .air)
        XCTAssertEqual(deleted.state(.init(x: 0, y: 2, z: 0)), stone)
        editing.undo()
        await editing.waitForAction()

        for (corner, x) in [("Corner A · X", 1), ("Corner B · X", 2)] {
            await input.layout()
            let editor = try await input.focus(corner)
            input.replace(editor, with: String(x))
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await input.layout()
        }
        XCTAssertEqual(editing.cornerA?.x, 1)
        XCTAssertEqual(editing.cornerB?.x, 2)
        XCTAssertNil(editing.selectedCells)
        await fixture.session.shutdown()
    }

    func testSingleBlockCoordinatesMoveOneCellUntilASecondCornerIsExplicitlyChosen() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 128, 8))
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.choose(.init(x: 1, y: 100, z: 1), extending: false)
        await editing.waitForSelection()
        let revision = await editing.document.revision
        let input = BoundsInputFixture(editing: editing)
        defer { input.close() }
        await input.layout()
        for (axis, value) in [("Y", 110), ("X", 3), ("Z", 4)] {
            let editor = try await input.focus("Corner A · " + axis)
            input.replace(editor, with: String(value))
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await input.layout()
            await editing.waitForSelection()
            XCTAssertEqual(editing.selection?.volume, 1)
            XCTAssertEqual(editing.cornerB, editing.cornerA)
            XCTAssertFalse(input.hints.contains { $0.accessibilityHelp()?.hasPrefix("Corner B · ") == true })
        }
        XCTAssertEqual(editing.cornerA, .init(x: 3, y: 110, z: 4))
        editing.choose(.init(x: 3, y: 100, z: 4), extending: true)
        await input.layout()
        await editing.waitForSelection()
        XCTAssertEqual(editing.selection?.volume, 11)
        XCTAssertTrue(input.hints.contains { $0.accessibilityHelp()?.hasPrefix("Corner B · Y\n") == true })
        XCTAssertEqual(editing.cornerA, .init(x: 3, y: 110, z: 4))
        XCTAssertEqual(editing.cornerB, .init(x: 3, y: 100, z: 4))
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertNil(editing.preview)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await fixture.session.shutdown()
    }

    func testBoundsCoordinatesCommitOnlyOnReturnAndNeverStartWorkWhileTyping() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(128, 8, 8))
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.init(x: 99, y: 1, z: 1), .init(x: 105, y: 3, z: 7)))
        await editing.waitForSelection()
        let input = BoundsInputFixture(editing: editing)
        defer { input.close() }
        await input.layout()
        let version = editing.selectionModel.targetVersion
        let information = editing.selectionModel.information.generation
        let revision = await editing.document.revision
        let editor = try await input.focus("Corner A · X")
        input.replace(editor, with: "9")
        await input.layout()
        XCTAssertEqual(editor.string, "9")
        XCTAssertEqual(editing.cornerA?.x, 99)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        XCTAssertEqual(editing.selectionModel.information.generation, information)
        editor.insertText("7", replacementRange: NSRange(location: editor.string.utf16.count, length: 0))
        await input.layout()
        XCTAssertEqual(editor.string, "97")
        XCTAssertEqual(editing.cornerA?.x, 99)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        XCTAssertEqual(editing.selectionModel.information.generation, information)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await input.layout()
        await editing.waitForSelection()
        XCTAssertEqual(editing.cornerA, .init(x: 97, y: 1, z: 1))
        XCTAssertEqual(editing.selectionModel.targetVersion, version + 1)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        XCTAssertNil(editing.preview)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        XCTAssertFalse(
            input.hints.contains { hint in
                let text = hint.accessibilityHelp() ?? ""
                return text.contains("Selection step") || text.hasPrefix("Increase ") || text.hasPrefix("Decrease ")
            })
        await fixture.session.shutdown()
    }

    func testInvalidBoundsReturnEscapeAndBlurDoNotChangeTheSelection() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(128, 8, 8))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.init(x: 99, y: 1, z: 1), .init(x: 105, y: 3, z: 7)))
        await editing.waitForSelection()
        let original = editing.selectionModel.snapshot
        let version = editing.selectionModel.targetVersion
        let input = BoundsInputFixture(editing: editing)
        defer { input.close() }
        await input.layout()
        for text in ["97.5", "9999999999999999999999999"] {
            let editor = try await input.focus("Corner A · X")
            input.replace(editor, with: text)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            await input.layout()
            XCTAssertEqual(editing.selectionModel.snapshot, original)
            XCTAssertEqual(editing.selectionModel.targetVersion, version)
            editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
            await input.layout()
            XCTAssertEqual(try input.field("Corner A · X").stringValue, "99")
            XCTAssertEqual(editing.selectionModel.snapshot, original)
        }
        let editor = try await input.focus("Corner B · Z")
        input.replace(editor, with: "4")
        input.window.makeFirstResponder(nil)
        await input.layout()
        XCTAssertEqual(try input.field("Corner B · Z").stringValue, "7")
        XCTAssertEqual(editing.selectionModel.snapshot, original)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        await fixture.session.shutdown()
    }

    func testStaleBoundsDraftCannotOverwriteAnotherSelectionAndGizmoChangesAppearAfterBlur() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(128, 8, 8))
        defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        editing.select(BlockSelection(.init(x: 99, y: 1, z: 1), .init(x: 105, y: 3, z: 7)))
        await editing.waitForSelection()
        let input = BoundsInputFixture(editing: editing)
        defer { input.close() }
        await input.layout()
        var editor = try await input.focus("Corner A · X")
        input.replace(editor, with: "97")
        editing.select(BlockSelection(.init(x: 99, y: 2, z: 1), .init(x: 107, y: 4, z: 7)))
        let replacement = editing.selectionModel.snapshot
        let version = editing.selectionModel.targetVersion
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        await input.layout()
        XCTAssertEqual(editing.selectionModel.snapshot, replacement)
        XCTAssertEqual(editing.selectionModel.targetVersion, version)
        editor = try await input.focus("Corner A · X")
        input.replace(editor, with: "93")
        editing.resizeSelection(a: .init(x: 90, y: 2, z: 1), b: .init(x: 107, y: 4, z: 7))
        await input.layout()
        XCTAssertEqual(editor.string, "93")
        input.window.makeFirstResponder(nil)
        await input.layout()
        XCTAssertEqual(try input.field("Corner A · X").stringValue, "90")
        XCTAssertEqual(editing.cornerA?.x, 90)
        XCTAssertEqual(editing.editHistory.currentWorldCursor, 0)
        await fixture.session.shutdown()
    }
}

@MainActor private final class BoundsInputFixture {
    let window: NSWindow
    let host: NSHostingView<AnyView>

    init(editing: EditingSession) {
        window = BoundsInputWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        host = NSHostingView(
            rootView: AnyView(
                SelectionBoundsPanel(editing: editing, compact: true)
                    .padding(8).frame(width: 320, height: 120, alignment: .topLeading).hoverHints()))
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: 320, height: 120)
    }

    var hints: [HoverHintTarget] { descendants(host).compactMap { $0 as? HoverHintTarget } }

    func layout() async {
        await waitForLayout(host)
    }

    func field(_ name: String) throws -> NSTextField {
        let hint = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true })
        let rect = hint.convert(hint.bounds, to: host)
        return try XCTUnwrap(
            descendants(host).compactMap { $0 as? NSTextField }.first { field in
                rect.contains(NSPoint(x: field.convert(field.bounds, to: host).midX, y: field.convert(field.bounds, to: host).midY))
            })
    }

    func focus(_ name: String) async throws -> NSTextView {
        let field = try field(name)
        XCTAssertTrue(window.makeFirstResponder(field))
        await layout()
        return try XCTUnwrap(field.currentEditor() as? NSTextView)
    }

    func replace(_ editor: NSTextView, with text: String) {
        editor.insertText(text, replacementRange: NSRange(location: 0, length: editor.string.utf16.count))
    }

    func close() {
        window.contentView = nil
        window.close()
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}

@MainActor private final class BoundsInputWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}
