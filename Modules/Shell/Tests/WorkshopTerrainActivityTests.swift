import Concurrency
import Document
import Formats
import Rendering
import Streaming
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorkshopTerrainActivityTests: XCTestCase {
    func testHiddenSourceDefersTerrainChangesAndResumesWithItsHistory() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8,4,8)); defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),coordinator = try XCTUnwrap(session.coordinator)
        let before = try await waitForTerrain(coordinator),camera = session.cameraPresentation
        let geometry = try await renderedTerrain(session)
        XCTAssertGreaterThan(before.loaded,0)
        XCTAssertGreaterThan(geometry.bytes,0)
        try await session.workshop.create(fixture.value,to: fixture.root.appendingPathComponent("copy.nbt"),newStructure: true)
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let point = BlockPosition(x: 1,y: 0,z: 1),selection = BlockSelection(point,point)
        let deferredBuilds = try await verifyDeferredChange(in: session,at: point,geometry: geometry)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)

        session.workshop.returnToDocument()
        await session.terrainDemand.wait()
        let resumed = try await waitForTerrain(coordinator)
        XCTAssertGreaterThan(resumed.products.meshBuilds,deferredBuilds)
        let current = try await renderedTerrain(session)
        XCTAssertEqual(current.revision,editing.documentRevision)
        XCTAssertEqual(current.pending,0)
        XCTAssertEqual(session.cameraPresentation,camera)
        XCTAssertTrue(session.workshop.editor === child)
        try await verifyUndo(in: session,selection: selection)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }

    func testRapidCopySwitchesAndIsolationChangesOnlyResumeTheVisibleDocument() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8,4,8)); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session,workshop = root.workshop
        let firstFile = fixture.root.appendingPathComponent("first.nbt"),secondFile = fixture.root.appendingPathComponent("second.nbt")
        try await workshop.create(fixture.value,to: firstFile,newStructure: true)
        let first = try XCTUnwrap(workshop.activeEditor)
        _ = try await waitForTerrain(XCTUnwrap(first.coordinator))
        try await erase(first,at: .init(x: 1,y: 0,z: 1))
        _ = try await waitForTerrain(XCTUnwrap(first.coordinator))
        try await workshop.create(fixture.value,to: secondFile,newStructure: true)
        let second = try XCTUnwrap(workshop.activeEditor),firstEditing = try XCTUnwrap(first.editing)
        _ = try await waitForTerrain(XCTUnwrap(second.coordinator))
        for _ in 0..<10 {
            workshop.returnToDocument()
            workshop.resume(first)
            workshop.resume(second)
        }
        firstEditing.isolation = BlockSelection(.zero,.init(x: 1,y: 0,z: 1))
        firstEditing.isolation = nil
        for session in [root,first,second] { await session.terrainDemand.wait() }
        let firstBuilds = try await verifyOnlyVisibleRebuilds(root: root,first: first,second: second)
        workshop.resume(first)
        await first.terrainDemand.wait(); await second.terrainDemand.wait()
        try await verifyResumedCopy(first,previousBuilds: firstBuilds)
        XCTAssertTrue(workshop.activeEditor === first)
        XCTAssertEqual(firstEditing.statusModel.history.entries.count,2)
        XCTAssertTrue(firstEditing.hasUnsavedChanges)
        XCTAssertTrue(workshop.retainedEditors.contains { $0 === second })
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstFile.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondFile.path))
        await root.shutdown()
    }

    func testOpeningAnInactiveDocumentDefersTerrainUntilActivation() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8,4,8)); defer { fixture.remove() }
        let session = fixture.session
        session.setTerrainActive(false)
        await fixture.open()
        let coordinator = try XCTUnwrap(session.coordinator)
        let hidden = try await waitForTerrain(coordinator)
        XCTAssertEqual(hidden.requested,0)
        XCTAssertEqual(hidden.products.meshBuilds,0)
        let camera = session.cameraPresentation
        session.moveCamera(to: SIMD3(10000,30,10000))
        session.setTerrainActive(true)
        session.moveCamera(to: camera.position)
        await session.terrainDemand.wait()
        let visible = try await waitForTerrain(coordinator)
        XCTAssertGreaterThan(visible.loaded,0)
        XCTAssertGreaterThan(visible.products.meshBuilds,0)
        await session.shutdown()
    }

    private func verifyDeferredChange(in session: DocumentSession,at point: BlockPosition,
        geometry: (revision: UInt64,bytes: Int,pending: Int)) async throws -> Int {
        let coordinator = try XCTUnwrap(session.coordinator)
        await session.terrainDemand.wait()
        let hidden = try await waitForTerrain(coordinator)
        try await erase(session,at: point)
        let deferred = try await waitForTerrain(coordinator)
        XCTAssertEqual(deferred.products.meshBuilds,hidden.products.meshBuilds,"A hidden document must defer terrain rebuilding")
        let unchanged = try await renderedTerrain(session)
        XCTAssertEqual(unchanged.bytes,geometry.bytes)
        XCTAssertEqual(unchanged.revision,geometry.revision)
        XCTAssertGreaterThan(unchanged.pending,0)
        return deferred.products.meshBuilds
    }

    private func verifyUndo(in session: DocumentSession,selection: BlockSelection) async throws {
        let editing = try XCTUnwrap(session.editing),coordinator = try XCTUnwrap(session.coordinator)
        let changed = try await editing.document.readSelection(selection)
        XCTAssertTrue(try XCTUnwrap(changed.state(.zero)).isAir)
        editing.undo(); await editing.waitForAction()
        _ = try await waitForTerrain(coordinator)
        let restored = try await editing.document.readSelection(selection)
        XCTAssertEqual(restored.state(.zero)?.name,"minecraft:stone")
    }

    private func verifyOnlyVisibleRebuilds(root: DocumentSession,first: DocumentSession,second: DocumentSession) async throws -> Int {
        let rootBefore = try await waitForTerrain(XCTUnwrap(root.coordinator))
        let firstBefore = try await waitForTerrain(XCTUnwrap(first.coordinator))
        let secondBefore = try await waitForTerrain(XCTUnwrap(second.coordinator))
        let firstPosition = AsyncTestCheckpoint(first.camera.position)
        first.moveCamera(to: SIMD3(10000,30,10000))
        try await erase(root,at: .init(x: 2,y: 0,z: 1))
        try await erase(first,at: .init(x: 2,y: 0,z: 1))
        try await erase(second,at: .init(x: 2,y: 0,z: 1))
        let rootHidden = try await waitForTerrain(XCTUnwrap(root.coordinator))
        let firstHidden = try await waitForTerrain(XCTUnwrap(first.coordinator))
        let secondVisible = try await waitForTerrain(XCTUnwrap(second.coordinator))
        XCTAssertTrue(root.workshop.activeEditor === second)
        XCTAssertEqual(rootHidden.products.meshBuilds,rootBefore.products.meshBuilds)
        XCTAssertEqual(firstHidden.products.meshBuilds,firstBefore.products.meshBuilds)
        XCTAssertEqual(firstHidden.readCount,firstBefore.readCount)
        XCTAssertGreaterThan(secondVisible.products.meshBuilds,secondBefore.products.meshBuilds)
        first.moveCamera(to: firstPosition.value)
        return firstHidden.products.meshBuilds
    }

    private func verifyResumedCopy(_ first: DocumentSession,previousBuilds: Int) async throws {
        let firstEditing = try XCTUnwrap(first.editing)
        let firstResumed = try await waitForTerrain(XCTUnwrap(first.coordinator))
        let firstGeometry = try await renderedTerrain(first)
        XCTAssertGreaterThan(firstResumed.products.meshBuilds,previousBuilds)
        XCTAssertEqual(firstGeometry.revision,firstEditing.documentRevision)
        XCTAssertEqual(firstGeometry.pending,0)
    }

    private func erase(_ session: DocumentSession,at point: BlockPosition) async throws {
        let editing = try XCTUnwrap(session.editing),selection = BlockSelection(point,point)
        editing.perform { document,id in try await document.fill(selection,with: .air,id: id) }
        await editing.waitForAction()
    }

    private func renderedTerrain(_ session: DocumentSession) async throws -> (revision: UInt64,bytes: Int,pending: Int) {
        let renderer = try XCTUnwrap(session.renderer),data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        return (try XCTUnwrap(report["document_revision"] as? UInt64),try XCTUnwrap(report["gpu_geometry_bytes"] as? Int),
            try XCTUnwrap(report["pending_replacements"] as? Int))
    }
}
