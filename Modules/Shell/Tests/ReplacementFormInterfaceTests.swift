import AppKit
import DataUI
import Editing
import Observation
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ReplacementFormInterfaceTests: XCTestCase {
    func testReplaceOriginAndPrepareStayFixedAcrossSingleMaterialsPreviewAndInvalidInput() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.setApplyImmediately(false)
        editing.select(.init(.init(x: 1, y: 0, z: 1), .init(x: 3, y: 0, z: 1)))
        session.openReplacement()
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1280, height: 800)] {
            let form = FormHost(WorkspaceToolDock(session: session, editing: editing).workspaceToolLayout(in: session), size: size)
            defer { form.close() }
            await waitForLayout(form.host)
            let before = try target("Preview replacement\n", in: form.host)
            let original = before.convert(before.bounds, to: form.host)
            XCTAssertTrue(form.host.bounds.contains(original))
            let help = descendants(form.host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
            XCTAssertFalse(
                help.contains {
                    $0.hasPrefix("Material mixture") || $0.hasPrefix("One material") || $0.hasPrefix("Block expressions")
                        || $0.hasPrefix("Condition expression") || $0.hasPrefix("Limit height")
                })
            let close = try target("Close replacement controls", in: form.host)
            let closeRect = close.convert(close.bounds, to: form.host)
            XCTAssertEqual(closeRect.midY, original.midY, accuracy: 1)
            XCTAssertTrue(form.host.bounds.contains(closeRect))
            XCTAssertEqual(help.filter { $0.hasPrefix("Close replacement controls") }.count, 1)
            XCTAssertEqual(close.toolTip, close.accessibilityHelp())
            let context = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
            XCTAssertEqual(context.minX, 48, accuracy: 1)
            XCTAssertEqual(context.minY, 52, accuracy: 1)
            editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
            editing.proposeReplacement()
            await editing.previewWork.wait()
            for state in 0..<4 {
                switch state {
                case 0: editing.chooseReplacementSource("minecraft:stone")
                case 1: editing.materialModel.replacement.blockIdentifier = "minecraft:oak_stairs[facing=east]"
                case 2: editing.materialModel.replacement.filterExpression = "solid &"
                default: editing.materialModel.replacement.filterExpression = "solid"
                }
                await waitForLayout(form.host)
                await editing.previewWork.wait()
                await waitForLayout(form.host)
                let current = try target("Preview replacement\n", in: form.host)
                XCTAssertEqual(current.convert(current.bounds, to: form.host), original)
                let currentClose = try target("Close replacement controls", in: form.host)
                XCTAssertEqual(currentClose.convert(currentClose.bounds, to: form.host), closeRect)
                XCTAssertGreaterThan(current.visibleRect.height, 20)
                let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
                XCTAssertEqual(panel.origin, context.origin)
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(panel), "\(size): \(panel)")
                XCTAssertTrue(session.replacementShown)
                if state == 2 { XCTAssertFalse(editing.canApplyPreview) }
            }
            editing.cancel()
        }
        await session.shutdown()
    }

    func testPaintKeepsItsMainControlsAndCatalogStartWhenGeometryAndSettingsChange() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let form = FormHost(WorkspaceToolDock(session: session, editing: editing).workspaceToolLayout(in: session), size: CGSize(width: 1040, height: 480))
        defer { form.close() }
        await waitForLayout(form.host)
        let control = try target("Place blocks\n", in: form.host)
        let mode = control.convert(control.bounds, to: form.host)
        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        for state in 0..<3 {
            editing.brushModel.brushShape = state == 0 ? .sphere : .cylinder
            session.inspectorBrushSettingsShown = state == 2
            editing.materialModel.blockIdentifier = state == 2 ? "minecraft:dirt" : "minecraft:stone"
            await waitForLayout(form.host)
            let current = try target("Place blocks\n", in: form.host)
            XCTAssertEqual(current.convert(current.bounds, to: form.host), mode)
            XCTAssertEqual(session.sceneOverlayFrames["overlay.context.catalog"]?.origin, catalog.origin)
            let shapes = descendants(form.host).compactMap { $0 as? NSPopUpButton }
            XCTAssertFalse(shapes.isEmpty)
            for shape in shapes {
                let cell = try XCTUnwrap(shape.cell as? NSPopUpButtonCell)
                XCTAssertNotEqual(cell.arrowPosition, .noArrow)
            }
            XCTAssertTrue(form.host.bounds.contains(current.convert(current.bounds, to: form.host)))
        }
        await session.shutdown()
    }

    func testExtendLayerKeepsTheSelectionSceneAndItsCommandVisibleInTheSmallViewport() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 8, y: 0, z: 3), .init(x: 10, y: 0, z: 4)))
        session.openTools(.extrusion)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let form = FormHost(WorkspaceToolDock(session: session, editing: editing).workspaceToolLayout(in: session), size: size)
            defer { form.close() }
            for immediate in [false, true] {
                editing.setApplyImmediately(immediate)
                await waitForLayout(form.host)
                let command = try target(immediate ? "Extend blocks\n" : "Preview extension\n", in: form.host)
                XCTAssertTrue(form.host.bounds.contains(command.convert(command.bounds, to: form.host)))
                XCTAssertEqual(command.visibleRect.height, command.bounds.height, accuracy: 1)
                let hints = descendants(form.host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
                XCTAssertTrue(hints.contains { $0.hasPrefix("Extension direction") })
                XCTAssertFalse(hints.contains { $0.hasPrefix("Nudge") })
                XCTAssertTrue(session.canPickScene)
                XCTAssertNotNil(editing.overlay)
            }
        }
        await session.shutdown()
    }

    func testPreviousHeightConditionHasAnExplicitTransitionAndNoHiddenHeightFields() async throws {
        let value = Expressions()
        value.condition = "minecraft:stone & y=-2..8"
        let original = Array(value.condition.utf8)
        let form = FormHost(
            BlockConditionsPanel(expression: Binding(get: { value.condition }, set: { value.condition = $0 }), materials: nil),
            size: CGSize(width: 320, height: 440))
        defer { form.close() }
        await waitForLayout(
            form.host,
            when: {
                self.descendants(form.host).contains { ($0 as? HoverHintTarget)?.accessibilityHelp()?.hasPrefix("Use selected area\n") == true }
            })
        let transition = try target("Use selected area\n", in: form.host)
        XCTAssertTrue(form.host.bounds.contains(transition.convert(transition.bounds, to: form.host)))
        let help = descendants(form.host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
        XCTAssertFalse(help.contains { $0.hasPrefix("Minimum height") || $0.hasPrefix("Maximum height") || $0.hasPrefix("Limit height") })
        XCTAssertEqual(Array(value.condition.utf8), original)
        XCTAssertFalse(descendants(form.host).compactMap { $0 as? NSTextField }.contains { $0.placeholderString == "Condition expression" })
    }

    func testUnsupportedAndInvalidExpressionsRemainByteExactWhenFormsAreShownAgain() async throws {
        let value = Expressions()
        let condition = Array(value.condition.utf8)
        for _ in 0..<2 {
            let form = FormHost(
                BlockConditionsPanel(expression: Binding(get: { value.condition }, set: { value.condition = $0 }), materials: nil),
                size: CGSize(width: 320, height: 440))
            defer { form.close() }
            for _ in 0..<4 { await waitForLayout(form.host) }
            XCTAssertEqual(Array(value.condition.utf8), condition)
            let help = descendants(form.host).compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
            XCTAssertFalse(help.contains { $0.hasPrefix("Exact block condition") || $0.hasPrefix("Condition expression") })
            XCTAssertNotNil(try target("Clear conditions\n", in: form.host))
        }
    }

    func testReturnToPendingWorkKeepsItsFormAndIsolateEscapeClearsBeforeReturning() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let parent = fixture.session
        let editing = try XCTUnwrap(parent.editing)
        editing.setApplyImmediately(false)
        editing.select(.init(.zero, .zero))
        parent.openReplacement()
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        editing.proposeReplacement()
        await editing.previewWork.wait()
        let original = editing.previewHistoryState
        let child = DocumentSession(options: parent.options, application: parent.application, role: .isolate)
        parent.isolatedDocument = child
        child.open(fixture.file, preparedMaterials: editing.exportMaterials)
        await child.waitForOpening()
        parent.workshop.resume(child)
        XCTAssertTrue(child.applyModeBlockingDocument === parent)
        XCTAssertTrue(child.applyModeDisabledReason?.contains(parent.title) == true)
        child.returnToApplyModeBlocker()
        XCTAssertFalse(parent.workshop.active)
        XCTAssertTrue(parent.replacementShown)
        XCTAssertEqual(editing.previewHistoryState, original)
        parent.workshop.resume(child)
        let isolated = try XCTUnwrap(child.editing)
        isolated.select(.init(.zero, .zero))
        child.escapeWorkspace()
        XCTAssertNil(isolated.selection)
        XCTAssertTrue(parent.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertFalse(parent.workshop.active)
        XCTAssertEqual(editing.previewHistoryState, original)
        await parent.shutdown()
    }

    func testRayAndVisibleSampleChooseTheSameSinglePaintMaterialAndCopyOptionsKeepTheBrush() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 1, y: 0, z: 2), extending: false)
        await editing.waitForSelection()
        session.useSelectedBlockForPainting()
        let identifier = editing.materialModel.blockIdentifier
        session.choosePointerTool(.select)
        editing.brushModel.placeBlocks = false
        session.pickSceneMaterial(fixture.ray(1.5))
        await editing.waitForAction()
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertTrue(editing.brushModel.placeBlocks)
        XCTAssertEqual(editing.materialModel.blockIdentifier, identifier)
        editing.retainClipboard(fixture.value)
        editing.paste(stamping: true)
        await editing.waitForDataChange()
        XCTAssertTrue(editing.isStamping)
        session.openCopyOptions()
        XCTAssertTrue(session.copyOptionsShown)
        XCTAssertTrue(editing.isStamping)
        session.escapeWorkspace()
        XCTAssertFalse(session.copyOptionsShown)
        XCTAssertTrue(editing.isStamping)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        let status = await editing.document.status()
        XCTAssertFalse(status.isDirty)
        await session.shutdown()
    }

    private func target(_ prefix: String, in view: NSView) throws -> HoverHintTarget {
        try XCTUnwrap(descendants(view).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    @Observable fileprivate final class Expressions {
        var condition = "nbt.Custom=\"é | &\" & y=0..64"
    }
}

@MainActor private final class FormHost {
    let host: NSHostingView<AnyView>
    private let window: NSWindow

    init<Content: View>(_ content: Content, size: CGSize) {
        host = NSHostingView(rootView: AnyView(content.font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
    }

    func close() {
        host.rootView = AnyView(EmptyView())
        window.contentView = nil
        window.close()
    }
}
