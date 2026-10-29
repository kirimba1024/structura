import AppKit
import Document
import Editing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateResumeTests: XCTestCase {
    func testMainModeReturnsToTheSameDirtyRoomAcrossTwentyDifferentSourceSelections() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let bytes = try Data(contentsOf: fixture.file)
        source.select(.init(.zero, .init(x: 2, y: 0, z: 2)))
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(room.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        copy.perform { document, id in try await document.fill(.init(point, point), with: .init(name: "minecraft:gold_block", properties: [:]), id: id) }
        await copy.waitForAction()
        XCTAssertTrue(copy.hasUnsavedChanges)
        room.camera.position = SIMD3(17, 8, -5)
        let camera = AsyncTestCheckpoint(room.cameraPresentation)
        let history = copy.statusModel.history
        let revision = copy.documentRevision
        let sourceRevision = source.documentRevision
        for index in 0..<20 {
            room.showWorld()
            if index.isMultiple(of: 2) { source.clear() } else { source.select(.init(.init(x: 7, y: 0, z: 7), .init(x: 8, y: 0, z: 8))) }
            XCTAssertNil(root.isolateWorkspaceUnavailable)
            root.showIsolate()
            await root.workshop.waitUntilReady()
            XCTAssertTrue(root.workshop.activeEditor === room)
            XCTAssertFalse(root.workshop.capturingIsolation)
            XCTAssertNil(root.workshop.opening)
            XCTAssertEqual(room.cameraPresentation, camera.value)
            XCTAssertEqual(copy.documentRevision, revision)
            XCTAssertEqual(copy.statusModel.history, history)
            XCTAssertTrue(copy.hasUnsavedChanges)
        }
        copy.undo()
        await copy.waitForAction()
        copy.redo()
        await copy.waitForAction()
        let captured = try await copy.document.readSelection(SelectionRequest(selection: .init(point, point)))
        XCTAssertEqual(captured.value.state(.zero)?.name, "minecraft:gold_block")
        XCTAssertEqual(source.documentRevision, sourceRevision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testIsolateShowsItsOwnFiveCameraValuesUnderTheCompass() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        let sourceCamera = root.camera.position
        source.select(.init(.zero, .init(x: 2, y: 0, z: 2)))
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        room.camera.position = SIMD3(12.5, 7.25, -4.5)
        room.camera.yaw = 33
        room.camera.pitch = 17
        let size = CGSize(width: 1040, height: 650)
        let host = NSHostingView(rootView: WorkspaceView(session: room).hoverHints().frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<5 {
            await Task.yield()
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
        }
        let hints = descendants(host).compactMap { $0 as? HoverHintTarget }
        for (name, value) in [("X", "12.5"), ("Y", "7.2"), ("Z", "-4.5"), ("Yaw", "33.0"), ("Pitch", "17.0")] {
            let field = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Local camera " + name + " · ") == true }, name)
            XCTAssertTrue(field.accessibilityHelp()?.contains(value) == true)
            XCTAssertTrue(host.bounds.contains(field.convert(field.bounds, to: host)))
        }
        let destination = try XCTUnwrap(CameraCoordinates.destination("21.5", axis: 0, position: room.camera.position))
        room.moveCamera(to: destination)
        XCTAssertEqual(room.camera.position.x, 21.5)
        XCTAssertEqual(root.camera.position, sourceCamera)
        room.showWorld()
        XCTAssertEqual(root.camera.position, sourceCamera)
        await root.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
}
