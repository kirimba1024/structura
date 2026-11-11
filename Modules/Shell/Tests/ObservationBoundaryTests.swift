import Document
import Editing
import MapsCore
import Meshing
import Observation
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class ObservationBoundaryTests: XCTestCase {
    @MainActor func testSelectionDoesNotNotifyBrushOrMaterialReaders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        let notifications = Mutex(0)
        withObservationTracking {
            _ = editing.brushModel.brushRadius
            _ = editing.materialModel.blockIdentifier
        } onChange: {
            notifications.withLock { $0 += 1 }
        }
        editing.choose(BlockPosition(x: 1, y: 2, z: 3), extending: false)
        XCTAssertEqual(notifications.withLock { $0 }, 0)
        editing.brushModel.brushRadius = 3
        XCTAssertEqual(notifications.withLock { $0 }, 1)
        editing.selectionModel.stop()
    }

    @MainActor func testMapUpdatesNotifyMapReadersWithoutPublishingTheWindow() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        let mapChanges = Mutex(0)
        let windowChanges = Mutex(0)
        withObservationTracking {
            _ = session.title
        } onChange: {
            windowChanges.withLock { $0 += 1 }
        }
        withObservationTracking {
            _ = session.maps.radius
        } onChange: {
            mapChanges.withLock { $0 += 1 }
        }
        session.maps.radius = 12
        session.maps.marker = BlockPosition(x: 1, y: 2, z: 3)
        session.maps.colorStyle = MapColorStyle(coloring: .height, contours: true)
        XCTAssertEqual(mapChanges.withLock { $0 }, 1)
        XCTAssertEqual(windowChanges.withLock { $0 }, 0)
    }

    @MainActor func testButtonsAndKeysUseTheSameCommandAvailability() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        XCTAssertFalse(EditorCommand.undo.enabled(in: editing))
        XCTAssertFalse(EditorCommand.redo.enabled(in: editing))
        XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
        XCTAssertFalse(EditorCommand.save.enabled(in: editing))
        XCTAssertEqual(EditorCommand.save.disabledReason(in: editing), "All changes are saved")
        editing.choose(BlockPosition(x: 1, y: 2, z: 3), extending: false)
        XCTAssertTrue(EditorCommand.delete.enabled(in: editing))
        editing.replacePreview(.edit(RegionEdit(selection: try XCTUnwrap(editing.selection), state: .air), label: "Remove"), accepting: editing.pendingNBTDraft)
        XCTAssertEqual(EditorCommand.primary(in: editing), .cancel)
        XCTAssertTrue(EditorCommand.apply.enabled(in: editing))
        XCTAssertTrue(EditorCommand.cancel.enabled(in: editing))
        XCTAssertFalse(EditorCommand.delete.enabled(in: editing))
        editing.brushModel.strokeActive = true
        XCTAssertFalse(EditorCommand.apply.enabled(in: editing))
        editing.cancelBackgroundWork()
    }
}
