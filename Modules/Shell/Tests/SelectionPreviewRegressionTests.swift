import Analysis
import AppKit
import Assets
import DataUI
import Editing
import Formats
import PixelUI
import SwiftUI
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SelectionPreviewRegressionTests: XCTestCase {
    func testVirtualCopyInfoListsItsMaterialsWhileKeepingTheSourceSelection() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(scenario.a)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 2, 2),
            palette: [BlockState(name: "minecraft:gold_block", properties: [:])], indices: Array(repeating: 0, count: 8), objects: [])
        editing.showVirtual(value, name: "Clean copy", origin: scenario.a.lower)
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.selection, scenario.a)
        XCTAssertEqual(InspectorPage.available(in: session, editing: editing), [.model, .textures, .info])
        let host = host(WorkspaceInspector(session: session, editing: editing, height: 900, initialPage: .info), size: CGSize(width: 320, height: 900))
        let copyMaterial = "minecraft:gold_block · 8 blocks"
        await waitForLayout(
            host,
            when: {
                editing.currentAnalysis != nil && !editing.fileBusy
                    && self.hints(host).contains { $0.accessibilityHelp() == copyMaterial }
            })
        let displayed = hints(host).compactMap { $0.accessibilityHelp() }
        XCTAssertTrue(displayed.contains { $0.hasPrefix("Selection materials\n") })
        XCTAssertTrue(displayed.contains(copyMaterial))
        XCTAssertFalse(displayed.contains("minecraft:stone · 8 blocks"))
        XCTAssertEqual(editing.selection, scenario.a)
        host.rootView = AnyView(EmptyView())
        await session.shutdown()
    }

    func testSelectionPagesToggleBackToModelAndNewSelectionsDoNotStartAnalysis() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.select(scenario.a)
        session.openSelectionInspector(.info)
        XCTAssertEqual(session.selectionInspectorPage, .info)
        session.closeToolControls()
        XCTAssertEqual(session.selectionInspectorPage, .info)
        session.closeSelectionInspector()
        session.openSelectionInspector(.info)
        XCTAssertEqual(session.selectionInspectorPage, .info)
        session.openSelectionInspector(.info)
        XCTAssertEqual(session.selectionInspectorPage, .model)
        session.openSelectionInspector(.info)
        let panel = WorkspaceInspector(session: session, editing: editing, height: 900, externalModel: true, selectionOverlay: true, selectionDetailsOnly: true)
        let host = host(panel, size: CGSize(width: 320, height: 900))
        await waitForLayout(
            host,
            when: {
                editing.currentAnalysis?.analysis.structure.occupiedCells == 8
                    && self.hints(host).contains { $0.accessibilityHelp() == "minecraft:stone · 8 blocks" }
            })
        XCTAssertEqual(editing.currentAnalysis?.analysis.structure.occupiedCells, 8)
        editing.select(scenario.b)
        XCTAssertEqual(session.selectionInspectorPage, .model)
        await waitForLayout(
            host,
            when: { self.hints(host).allSatisfy { $0.accessibilityHelp()?.hasPrefix("Selection materials\n") != true } })
        await editing.waitForSelection()
        await editing.waitForDataChange()
        XCTAssertNil(editing.currentAnalysis)
        XCTAssertFalse(editing.analyzingSelection)
        XCTAssertFalse(editing.fileBusy)
        session.openSelectionInspector(.info)
        await waitForLayout(
            host,
            when: {
                editing.currentAnalysis?.analysis.structure.occupiedCells == 27
                    && self.hints(host).contains { $0.accessibilityHelp() == "minecraft:gold_block · 27 blocks" }
            })
        await editing.waitForDataChange()
        XCTAssertEqual(editing.currentAnalysis?.analysis.structure.occupiedCells, 27)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp() == "minecraft:stone · 8 blocks" })
        editing.showVirtual(scenario.fixture.value, name: "Virtual copy")
        XCTAssertEqual(session.selectionInspectorPage, .model)
        host.rootView = AnyView(EmptyView())
        await session.shutdown()
    }

    func testFlyingPassesPreviewGesturesThroughAndLeavesItsCameraUnchanged() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let canvas = SelectionModelCanvas(session: session, presentation: editing.projections.presentation)
        canvas.frame = CGRect(x: 0, y: 0, width: 240, height: 180)
        let window = PreviewWindow(contentRect: canvas.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer {
            window.contentView = nil
            window.close()
        }
        let event = PreviewGesture()
        event.previewWindow = window
        for kind: NSEvent.EventType in [.scrollWheel, .magnify] {
            event.kind = kind
            let before = editing.projections.orbit
            XCTAssertNil(canvas.filterGesture(event))
            XCTAssertNotEqual(editing.projections.orbit, before)
        }
        event.clicks = 1
        editing.projections.mode = .model
        editing.projections.rotationPaused = false
        canvas.mouseDown(with: event)
        XCTAssertFalse(canvas.advanceMotion(at: 500))
        session.toggleLook()
        XCTAssertTrue(session.isFlying)
        XCTAssertTrue(canvas.advanceMotion(at: 500.05))
        let orbit = editing.projections.orbit
        for kind: NSEvent.EventType in [.scrollWheel, .magnify] {
            event.kind = kind
            XCTAssertTrue(canvas.filterGesture(event) === event)
        }
        canvas.scrollWheel(with: event)
        canvas.magnify(with: event)
        canvas.mouseDown(with: event)
        canvas.mouseDragged(with: event)
        XCTAssertEqual(editing.projections.orbit, orbit)
        session.toggleLook()
        XCTAssertTrue(canvas.advanceMotion(at: 500.1))
        let returnedOrbit = editing.projections.orbit
        event.kind = .scrollWheel
        XCTAssertNil(canvas.filterGesture(event))
        XCTAssertNotEqual(editing.projections.orbit, returnedOrbit)
        await session.shutdown()
    }

    func testSelectionModelKeepsAGapBeforeTheHUD() {
        for width in [1040.0, 1280, 1600] {
            for rightInset in [0.0, 320] {
                let size = CGSize(width: width, height: 480)
                let layout = WorkspaceSelectionLayout(size: size, rightInset: rightInset)
                let hudLeft = width - rightInset - 8 - WorkspaceSelectionLayout.hudWidth
                XCTAssertEqual(layout.model.maxX + 8, hudLeft, accuracy: 0.5)
            }
        }
    }

    func testPreparingAndReadyHoverReserveTheSameEquipmentRow() async throws {
        let stack: (String) -> NBT = { .compound(["id": .string("minecraft:" + $0), "count": .int(1)]) }
        let entity = WorldEntity(
            id: "minecraft:skeleton", position: .zero, yaw: 0,
            data: .compound([
                "equipment": .compound(["mainhand": stack("bow"), "offhand": stack("shield"), "head": stack("iron_helmet")])
            ]))
        let status = EntityStatus(entity: entity, name: "Skeleton", guide: nil)
        let equipment = status.equipment.map(\.detail)
        XCTAssertEqual(equipment.count, 3)
        let modelHelp = "Ready target model"
        let host = host(Color.clear, size: CGSize(width: TargetMiniInspector.width, height: TargetMiniInspector.maximumHeight))
        var firstFrames: [CGRect]?
        for preparing in [true, false] {
            host.rootView = AnyView(
                TargetInspectorContent(
                    name: status.name, image: nil, status: status, facts: [], materials: nil,
                    preparing: preparing, model: preparing ? nil : AnyView(Color.clear.hoverHint(modelHelp))
                ).hoverHints())
            await waitForLayout(
                host,
                when: {
                    let help = self.visibleHints(host).compactMap { $0.accessibilityHelp() }
                    return equipment.allSatisfy(help.contains) && help.contains(modelHelp) == !preparing
                })
            let displayed = visibleHints(host)
            let frames = try equipment.map { detail in
                let target = try XCTUnwrap(displayed.first { $0.accessibilityHelp() == detail }, detail)
                return target.convert(target.bounds, to: host)
            }
            if let firstFrames { XCTAssertEqual(frames, firstFrames) } else { firstFrames = frames }
        }
    }

    func testFirstIssueAndLargeCountsDoNotMoveTheNextToolbarControl() async throws {
        let log = IssueLog(directory: nil, mode: .off)
        let host = host(
            HStack(spacing: 4) {
                IssuesButton(log: log, open: {})
                IconActionButton("cube", title: "Next control", detail: "Layout probe") {}
            }.fixedSize(), size: CGSize(width: 100, height: 36))
        let issuesPrefix = "Issues · "
        let nextHelp = "Next control\nLayout probe"
        var initial: CGRect?
        for count in [0, 1, IssueLog.capacity] {
            for index in log.issues.count..<count { log.report("Issue \(index)") }
            let issueAtCount = {
                self.visibleHints(host).first { target in
                    guard let help = target.accessibilityHelp(), help.hasPrefix(issuesPrefix) else { return false }
                    return Int(help.dropFirst(issuesPrefix.count).prefix(while: \.isNumber)) == count
                }
            }
            await waitForLayout(
                host,
                when: {
                    issueAtCount() != nil && self.visibleHints(host).contains { $0.accessibilityHelp() == nextHelp }
                })
            let issue = try XCTUnwrap(issueAtCount())
            XCTAssertEqual(issue.bounds.width, 48)
            let next = try XCTUnwrap(visibleHints(host).first { $0.accessibilityHelp() == nextHelp })
            let frame = next.convert(next.bounds, to: host)
            if let initial { XCTAssertEqual(frame, initial) } else { initial = frame }
        }
    }

    private func host(_ content: some View, size: CGSize) -> NSHostingView<AnyView> {
        let host = NSHostingView(rootView: AnyView(content.font(Appearance.body).buttonStyle(PixelButtonStyle()).hoverHints()))
        host.frame = CGRect(origin: .zero, size: size)
        return host
    }

    private func visibleHints(_ view: NSView) -> [HoverHintTarget] {
        hints(view).filter { !$0.visibleRect.isEmpty }
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
    }
}

private final class PreviewWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

private final class PreviewGesture: NSEvent, @unchecked Sendable {
    weak var previewWindow: NSWindow?
    var kind = NSEvent.EventType.scrollWheel
    var clicks = 2
    override var type: NSEvent.EventType { kind }
    override var window: NSWindow? { previewWindow }
    override var locationInWindow: NSPoint { NSPoint(x: 120, y: 90) }
    override var scrollingDeltaY: CGFloat { 4 }
    override var hasPreciseScrollingDeltas: Bool { false }
    override var magnification: CGFloat { 0.5 }
    override var clickCount: Int { clicks }
    override var deltaX: CGFloat { 16 }
    override var deltaY: CGFloat { 8 }
}
