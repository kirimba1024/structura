import Diagnostics
import Document
import Editing
import Formats
import Meshing
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class FiniteSceneRayTests: XCTestCase {
    func testStandaloneStructureMissesClearSelectionAndHoverWithoutInventingColumns() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(17, 10, 22))
        defer { fixture.remove() }
        await fixture.open()
        let bytes = try Data(contentsOf: fixture.file)
        try await verifyMisses(in: fixture.session)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await fixture.session.shutdown()
    }

    func testIsolateMissesAndRecoveryLeaveTheSourceDocumentUnchanged() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32, 12, 32))
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let selection = BlockSelection(.zero, .init(x: 16, y: 9, z: 21))
        original.select(selection)
        await original.waitForSelection()
        let bytes = try Data(contentsOf: fixture.file)
        let camera = root.cameraPresentation
        let history = await original.document.history()
        let revision = original.documentRevision
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertEqual(child.editing?.documentBounds?.dimensions, SIMD3(17, 10, 22))
        try await verifyMisses(in: child)
        let after = await original.document.history()
        XCTAssertEqual(after, history)
        XCTAssertEqual(original.documentRevision, revision)
        XCTAssertEqual(original.selection, selection)
        XCTAssertEqual(root.cameraPresentation, camera)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await root.shutdown()
    }

    func testWorldUnknownUnfinishedAndCorruptColumnsStillRejectPickingAndPreserveSelection() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let source = DocumentSource(
            column: ChunkColumn(
                address: address, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.init(name: "minecraft:stone", properties: [:])], indices: [UInt16](repeating: 0, count: 4096))],
                sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        for failure in ["missing", "unfinished", "Corrupt NBT payload"] {
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/world-ray-" + failure)) { requested in
                if requested == address { return source }
                if failure == "unfinished" { throw WorldError.notGenerated }
                if failure != "missing" { throw WorldError.invalid(failure) }
                return nil
            }
            let editing = EditingSession(document: document) { _ in }
            defer { editing.retire() }
            let issues = IssueLog(directory: nil)
            editing.issues = issues
            let point = BlockPosition(x: 2, y: 2, z: 2)
            editing.select(BlockSelection(point, point))
            await editing.waitForSelection()
            let before = issues.issues.count
            let original = await document.snapshot().stateDigest
            let ray = BlockRay(origin: SIMD3(17.5, 5, 2.5), direction: SIMD3(0, -1, 0))
            editing.pick(ray, extending: false)
            await editing.waitForSelection()
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            XCTAssertNotNil(editing.statusModel.actionError)
            XCTAssertEqual(issues.issues.count, before + 1)
            if failure == "missing" { XCTAssertTrue(editing.statusModel.actionError?.contains("unavailable column") == true) }
            if failure == "Corrupt NBT payload" { XCTAssertTrue(editing.statusModel.actionError?.contains(failure) == true) }
            let drag = EntityDragSession()
            drag.begin(ray, editing: editing)
            drag.move(ray)
            await drag.waitUntilIdle()
            drag.release(ray)
            await drag.waitUntilIdle()
            XCTAssertNotNil(editing.statusModel.actionError)
            XCTAssertEqual(issues.issues.count, before + 2)
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            XCTAssertNil(editing.preview)
            let after = await document.snapshot().stateDigest
            XCTAssertEqual(after, original)
            let history = await document.history()
            XCTAssertTrue(history.entries.isEmpty)
        }
    }

    private func verifyMisses(in session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        let document = editing.document
        let before = await document.snapshot()
        let bounds = await document.bounds
        let history = await document.history()
        let issueCount = session.issues.issues.count
        let moveError = "Unable to move selection: No surface at the release point"
        let point = BlockPosition(x: 9, y: 0, z: 9)
        let known = session.sceneRay(BlockRay(origin: SIMD3(9.5, 5, 9.5), direction: SIMD3(0, -1, 0)))
        for direction in [SIMD3<Double>(1, 0, 0), SIMD3(-1, 0, 0), SIMD3(0, 0, 1), SIMD3(0, 0, -1), SIMD3(0, 1, 0)] {
            let ray = session.sceneRay(BlockRay(origin: SIMD3(11.95, 6.72, 11.76), direction: direction))
            if direction == SIMD3(1, 0, 0) {
                do {
                    _ = try await ray.target { try await document.column($0) }
                    XCTFail("The unchanged storage reader must distinguish absent columns from known structure space")
                } catch let failure as BlockRay.UnavailableColumn {
                    XCTAssertEqual(failure.column, .init(x: 2, z: 0))
                }
            }
            for entities in [false, true] {
                session.inspection.update(known, entities: entities)
                await session.inspection.waitUntilIdle()
                XCTAssertEqual(session.inspection.block, point)
                session.inspection.update(ray, entities: entities)
                await session.inspection.waitUntilIdle()
                XCTAssertNil(session.inspection.block)
                XCTAssertNil(session.inspection.entity)
                XCTAssertTrue(session.inspection.label.isEmpty, session.inspection.label)
            }
            editing.select(BlockSelection(point, point))
            await editing.waitForSelection()
            editing.pick(ray, extending: true)
            await editing.waitForSelection()
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            editing.pick(ray, extending: false)
            await editing.waitForSelection()
            XCTAssertNil(editing.selection)
            XCTAssertNil(editing.statusModel.actionError, editing.statusModel.message)
            editing.pick(known, extending: false)
            await editing.waitForSelection()
            XCTAssertEqual(editing.selection, BlockSelection(point, point))
            for (start, findsSource) in [(ray, false), (known, true)] {
                session.entityDrag.begin(start, editing: editing, session: session)
                session.entityDrag.move(ray)
                await session.entityDrag.waitUntilIdle()
                session.entityDrag.release(ray)
                await session.entityDrag.waitUntilIdle()
                XCTAssertEqual(editing.selection, BlockSelection(point, point))
                XCTAssertNil(editing.preview)
                XCTAssertEqual(editing.statusModel.actionError, findsSource ? moveError : nil)
            }
        }
        let absent = try await document.column(.init(x: -1, z: 0))
        let after = await document.snapshot()
        let afterBounds = await document.bounds
        let afterHistory = await document.history()
        XCTAssertNil(absent)
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(after.revision, before.revision)
        XCTAssertEqual(afterBounds, bounds)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(session.issues.issues.count, issueCount + 1)
        XCTAssertEqual(session.issues.issues.last?.text, moveError)
    }
}
