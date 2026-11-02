import DataEditing
import Document
import Editing
import Formats
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class SessionOwnershipTests: XCTestCase {
    func testApplicationDoesNotRetainDocumentGraph() throws {
        var root: DocumentSession? = DocumentSession(options: try LaunchOptions([]))
        var child: DocumentSession? = DocumentSession(options: try LaunchOptions([]), application: root!.application)
        weak var rootReference = root
        weak var childReference = child
        weak var application = root?.application
        root?.workshopDocument = child
        XCTAssertTrue(root?.workshop.editor === child)
        XCTAssertTrue(child?.application === application)
        child = nil
        root = nil
        XCTAssertNil(rootReference)
        XCTAssertNil(childReference)
        XCTAssertNil(application)
    }

    func testApplicationDoesNotRetainIndependentIsolationBesideItsSource() throws {
        var root: DocumentSession? = DocumentSession(options: try LaunchOptions([]))
        var source: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: root!.application)
        var isolated: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: root!.application)
        weak var sourceReference = source
        weak var isolatedReference = isolated
        weak var application = root?.application
        root?.workshopDocument = source
        root?.isolatedDocument = isolated
        XCTAssertEqual(root?.workshop.documents.count,2)
        source = nil; isolated = nil; root = nil
        XCTAssertNil(sourceReference)
        XCTAssertNil(isolatedReference)
        XCTAssertNil(application)
    }

    func testReplacingTheCurrentStructureReleasesThePreviousEditor() async throws {
        var owner: DocumentSession? = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        var previous: DocumentSession? = DocumentSession(options: try LaunchOptions([]),application: owner!.application)
        owner?.workshopDocument = previous
        weak var previousReference = previous
        weak var ownerReference = owner
        weak var applicationReference = owner?.application
        previous = nil
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [.air],indices: [0],objects: [])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("Virtual.nbt")
        try await owner!.workshop.create(value,to: file,newStructure: true)
        XCTAssertTrue(previousReference == nil)
        XCTAssertEqual(owner?.workshop.documents.count,1)
        await owner?.shutdown()
        owner = nil
        XCTAssertNil(ownerReference)
        XCTAssertNil(previousReference)
        XCTAssertNil(applicationReference)
    }

    func testClosingWorkshopKeepsPrimaryDocumentAndApplication() async throws {
        let root = DocumentSession(options: try LaunchOptions([]))
        var child: DocumentSession? = DocumentSession(options: try LaunchOptions([]), application: root.application)
        weak var childReference = child
        root.workshopDocument = child
        child = nil
        await root.workshop.close()
        XCTAssertNil(childReference)
        XCTAssertNil(root.workshop.editor)
        XCTAssertTrue(root.application.document === root)
        XCTAssertFalse(root.closing)
    }

    func testToolChangesAndPlacementHaveOneOwnerWithoutAViewportUpdate() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.choosePointerTool(.erase)
        XCTAssertEqual(session.selectedPointerTool,.erase)
        XCTAssertEqual(session.editorMode,.erase)
        session.openTools(.wiki)
        XCTAssertEqual(session.selectedPointerTool,.select)
        XCTAssertEqual(editing.brushModel.pointerTool,.select)
        session.closeTools()
        XCTAssertEqual(session.selectedPointerTool,.erase)
        session.choosePointerTool(.paint)
        try session.placeCopy(fixture.value,blocks: true,creatures: true)
        XCTAssertNotNil(editing.preview)
        XCTAssertEqual(session.selectedPointerTool,.paint)
        XCTAssertEqual(editing.brushModel.pointerTool,.paint)
        editing.cancel(); await editing.waitForDataChange()
        XCTAssertEqual(session.selectedPointerTool,.paint)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }

    func testNBTPreviewBelongsToTheSessionAndRejectsInputABAWithoutAView() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        session.openDataEditor(); await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext),original = try Data(contentsOf: fixture.file)
        let baseline = editing.objectModel.objectNBT
        let requested = baseline.replacingOccurrences(of: "99L",with: "101L")
        XCTAssertNotEqual(requested,baseline)
        editing.objectModel.objectNBT = requested
        session.refreshDataPreview(context)
        editing.objectModel.objectNBT = baseline
        editing.objectModel.objectNBT = requested
        await session.waitForDataPreview()
        XCTAssertNil(editing.preview)
        let notification = Task { session.refreshDataPreview(context) }
        await notification.value; notification.cancel()
        await session.waitForDataPreview()
        XCTAssertTrue(editing.canApplyPreview)
        editing.apply(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        XCTAssertEqual(try Data(contentsOf: fixture.file),original)
        let changed = AsyncTestCheckpoint(try await editing.document.readSelection(BlockSelection(point,point)))
        XCTAssertEqual(changed.value.objects.first?.data["CustomChest"],.long(101))
        editing.undo(); await editing.waitForAction()
        let undone = AsyncTestCheckpoint(try await editing.document.readSelection(BlockSelection(point,point)))
        XCTAssertEqual(undone.value.objects.first?.data["CustomChest"],.long(99))
        editing.redo(); await editing.waitForAction()
        try await editing.saveAccepted(refreshView: false)
        XCTAssertEqual(try StructureFormat.read(fixture.file).objects.first?.data["CustomChest"],.long(101))
        await session.shutdown()
    }

    func testLateNBTPreparationCannotPublishAfterLeavingItsContext() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        session.openDataEditor(); await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        editing.objectModel.objectNBT = editing.objectModel.objectNBT.replacingOccurrences(of: "99L",with: "102L")
        let text = editing.objectModel.objectNBT,gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let began = expectation(description: "NBT worker held")
        let holding = Task { try await editing.files.run { began.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [began],timeout: 5)
        session.refreshDataPreview(context)
        let pending = session.dataPreviewTask
        let deadline = ProcessInfo.processInfo.systemUptime+5
        while !editing.busy,ProcessInfo.processInfo.systemUptime < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(editing.busy)
        session.refreshDataPreview(context)
        XCTAssertNotNil(session.dataPreviewID)
        session.showScene(preservingPreview: true)
        gate.signal(); _ = try await holding.value
        await pending?.value; await editing.waitForDataChange(); await editing.previewWork.wait()
        XCTAssertNil(session.activeDataContext)
        XCTAssertNil(editing.preview)
        XCTAssertEqual(editing.objectModel.drafts.current(.block(point))?.text,text)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        await session.shutdown()
    }
}
