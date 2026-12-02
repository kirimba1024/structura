import Analysis
import AppKit
import Assets
import Document
import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateRoomRenderingTests: XCTestCase {
    func testSixDirectionsRenderTheWholeCreatureWithoutChangingItsSavedPose() throws {
        let value = room()
        let sheet = try SelectionProjections.render(
            value, origin: .zero, materials: TestResources.java1211Materials(), coloring: .blocks, layers: [], scope: .structure)
        XCTAssertEqual(sheet.views.map(\.geometry.projection), SelectionProjections.order)
        XCTAssertGreaterThan(Set(sheet.views.map { Data($0.pixels) }).count, 2)
        let blocks = try SelectionProjections.render(
            value.withoutEntities, origin: .zero, materials: TestResources.java1211Materials(), coloring: .blocks, layers: [], scope: .structure)
        XCTAssertNotEqual(sheet.views.map(\.pixels), blocks.views.map(\.pixels))
        XCTAssertEqual(value.entities?.first?["Foreign"], .long(99))
        XCTAssertEqual(value.entities?.first?["Rotation"], .list(type: 5, [.float(13), .float(-8)]))
    }

    func testPanZoomAndDoubleClickOnlyChangeTheView() throws {
        let sheet = try SelectionProjections.render(
            room(), origin: .zero, materials: TestResources.java1211Materials(), coloring: .blocks, layers: [], scope: .structure)
        let view = try XCTUnwrap(sheet.views.first)
        let canvas = IsolateProjectionCanvas(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        canvas.image = try XCTUnwrap(PixelImage.rgba(Data(view.pixels), width: view.pixelWidth, height: view.pixelHeight))
        canvas.projection = view
        let image = canvas.image
        canvas.viewport.magnify(by: 4, image: SIMD2(view.pixelWidth, view.pixelHeight), in: SIMD2(320, 240))
        let before = canvas.viewport
        func event(_ type: NSEvent.EventType, _ x: CGFloat, clicks: Int = 1) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: 120), modifierFlags: [], timestamp: 1,
                    windowNumber: 0, context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
        }
        canvas.mouseDown(with: try event(.leftMouseDown, 160))
        canvas.mouseDragged(with: try event(.leftMouseDragged, 180))
        canvas.mouseUp(with: try event(.leftMouseUp, 180))
        XCTAssertNotEqual(canvas.viewport, before)
        let panned = canvas.viewport
        canvas.mouseDown(with: try event(.leftMouseDown, 160, clicks: 2))
        canvas.mouseUp(with: try event(.leftMouseUp, 160, clicks: 2))
        XCTAssertEqual(canvas.viewport, panned)
        XCTAssertTrue(canvas.image === image)
        XCTAssertFalse(canvas.toolTip?.contains("expand") == true)
    }

    func testIdenticalProjectionUpdatesAndClampedGesturesDoNotRedraw() throws {
        let sheet = try SelectionProjections.render(
            room(), origin: .zero, materials: TestResources.java1211Materials(), coloring: .blocks, layers: [], scope: .structure)
        let projection = try XCTUnwrap(sheet.views.first)
        let image = try XCTUnwrap(PixelImage.rgba(Data(projection.pixels), width: projection.pixelWidth, height: projection.pixelHeight))
        let canvas = ProjectionDisplayProbe(frame: CGRect(x: 0, y: 0, width: 320, height: 240))
        var published: [ProjectionViewport] = []
        canvas.changed = { published.append($0) }
        canvas.show(image, projection: projection, groundY: nil, viewport: ProjectionViewport())
        canvas.invalidations = 0
        for _ in 0..<120 { canvas.show(image, projection: projection, groundY: nil, viewport: ProjectionViewport()) }
        func key(_ character: String) throws -> NSEvent {
            try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, characters: character,
                    charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0))
        }
        for _ in 0..<20 { canvas.keyDown(with: try key("-")) }
        XCTAssertEqual(canvas.invalidations, 0)
        XCTAssertTrue(published.isEmpty)
        XCTAssertTrue(canvas.image === image)

        canvas.keyDown(with: try key("+"))
        XCTAssertEqual(canvas.invalidations, 1)
        XCTAssertEqual(published.count, 1)
        XCTAssertEqual(canvas.viewport.zoom, 2)
        canvas.show(image, projection: projection, groundY: nil, viewport: canvas.viewport)
        XCTAssertEqual(canvas.invalidations, 1)
    }

    func testCapturedCreatureCanBecomeABlockStructureAndUndoWithoutUnknownHoles() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:pig")
        defer { fixture.remove() }
        await fixture.open()
        let source = try XCTUnwrap(fixture.session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        source.select(entity)
        await source.waitForSelection()
        fixture.session.isolateSelection()
        await fixture.session.workshop.waitUntilReady()
        let child = try XCTUnwrap(fixture.session.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        let issues = child.issues.occurrenceCount
        child.inspection.update(BlockRay(origin: .init(0.5, 2, 0.5), direction: .init(0, -1, 0)), entities: false, placing: true, planeY: 0)
        await child.inspection.waitUntilIdle()
        XCTAssertEqual(child.inspection.block, .zero)
        XCTAssertTrue(child.inspection.preview.message.isEmpty, child.inspection.preview.message)
        XCTAssertEqual(child.issues.occurrenceCount, issues)
        projections.shown = true
        await projections.waitUntilIdle()
        let saved = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        for point in [BlockPosition(x: 1, y: 0, z: 0), .init(x: 3, y: 0, z: 3)] {
            let edit = try RegionEdit(selection: .init(point, point), state: .init(name: "minecraft:oak_log", properties: ["axis": "y"]))
                .expandingStructure()
            let change = try await editing.document.edit([edit], label: "Build", id: UUID())
            await editing.changed(change)
            await projections.waitUntilIdle()
            XCTAssertNil(projections.failure, projections.status)
            XCTAssertEqual(projections.composition?.excluded, 0)
            XCTAssertEqual(projections.requestedBounds, editing.documentBounds)
        }
        editing.undo()
        await editing.waitForAction()
        await projections.waitUntilIdle()
        XCTAssertNil(projections.failure, projections.status)
        let current = try await editing.document.readSelection(try XCTUnwrap(editing.documentBounds))
        XCTAssertEqual(current.entities, saved.entities)
        XCTAssertFalse(current.indices.contains(BlockClipboard.omitted))
        await fixture.session.shutdown()
    }

    func testSixViewsStayVisibleWithoutExpansionControls() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/whole-room-views")) { _ in nil }
        let projections = ProjectionSession(document: document, scope: .structure)
        projections.mode = .sides
        projections.materials = try TestResources.java1211Materials()
        projections.showVirtual(room())
        await projections.waitUntilIdle()
        for height: CGFloat in [480, 900] {
            let host = NSHostingView(rootView: IsolateProjectionPanel(projections: projections, height: height).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 304, height: height)
            await waitForLayout(host)
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let views = descendants(host)
            XCTAssertEqual(views.compactMap { $0 as? IsolateProjectionCanvas }.count, 6)
            let hints = views.compactMap { ($0 as? HoverHintTarget)?.accessibilityHelp() }
            XCTAssertTrue(hints.contains { $0.hasPrefix("Fit all six views") })
            XCTAssertFalse(hints.contains { $0.hasPrefix("Expand ") || $0.hasPrefix("Back to six sides") })
        }
    }

    private func room() -> BlockClipboard {
        var indices = [UInt32](repeating: 0, count: 8 * 6 * 8)
        indices[0] = 1
        let entity = NBT.compound([
            "id": .string("minecraft:cow"), "UUID": .ints([1, 0, 0, 0]),
            "Pos": .list(type: 6, [.double(4.5), .double(3), .double(4.5)]),
            "Rotation": .list(type: 5, [.float(13), .float(-8)]), "Health": .float(10), "Foreign": .long(99),
        ])
        return BlockClipboard(
            dataVersion: 3955, size: SIMD3(8, 6, 8), palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: indices, objects: [], entities: [entity])
    }
}

@MainActor private final class ProjectionDisplayProbe: IsolateProjectionCanvas {
    var invalidations = 0

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidations += 1
        super.setNeedsDisplay(invalidRect)
    }
}
