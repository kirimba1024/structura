import XCTest
@testable import Structura

@MainActor final class EditProposalTests: XCTestCase {
    func testReplaceUsesAnyCatalogBlockAndMatchesItsExactState() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        try await fixture.document.restore()
        let first = BlockPosition(x: 1,y: 1,z: 1),second = BlockPosition(x: 2,y: 1,z: 1)
        let horizontal = try BlockCatalog.resolve("oak_log[axis=x]"),vertical = try BlockCatalog.resolve("oak_log[axis=y]")
        _ = try await fixture.document.fill(BlockSelection(first,first),with: horizontal,id: UUID())
        _ = try await fixture.document.fill(BlockSelection(second,second),with: vertical,id: UUID())
        fixture.editing.select(BlockSelection(first,second))
        fixture.editing.materialModel.replaceIdentifier = horizontal.identifier
        fixture.editing.materialModel.blockIdentifier = "glass"
        fixture.editing.propose(erase: false,replace: true)
        XCTAssertNotNil(fixture.editing.preview)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let column = try await fixture.document.column(first.column)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),try BlockCatalog.resolve("glass"))
        XCTAssertEqual(column?.sections[0]?.state(2,1,1),vertical)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count,3)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = try await fixture.document.column(first.column)
        XCTAssertEqual(undone?.sections[0]?.state(1,1,1),horizontal)
        XCTAssertEqual(undone?.sections[0]?.state(2,1,1),vertical)
        await fixture.editing.finish(persistSelection: false)
    }

    func testFailedApplyKeepsTheProposalAvailableForRetryOrCancel() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        try await fixture.document.restore()
        let point = BlockPosition(x: 48,y: 1,z: 48),selection = BlockSelection(point,point)
        fixture.editing.acceptProposal(.edit(RegionEdit(selection: selection,state: try BlockCatalog.resolve("glass"))))
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        XCTAssertEqual(fixture.editing.preview?.selection,selection)
        let history = await fixture.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertFalse(fixture.editing.statusModel.message.isEmpty)
        fixture.editing.cancel()
        XCTAssertNil(fixture.editing.preview)
        await fixture.editing.finish(persistSelection: false)
    }

    func testClipboardEditStaysAtItsTargetAndIsAcceptedOnceWithKeepPlacing() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        try await fixture.document.restore()
        let point = BlockPosition(x: 2,y: 2,z: 2),selection = BlockSelection(point,point)
        let glass = BlockState(name: "minecraft:glass",properties: [:])
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [glass],indices: [0],objects: [])
        fixture.editing.keepPlacing = true
        fixture.editing.acceptProposal(.edit(RegionEdit(selection: selection,state: BlockState.air,clipboard: clipboard),label: "Paint stroke"))
        XCTAssertFalse(try XCTUnwrap(fixture.editing.preview).isPlacement)
        XCTAssertFalse(try XCTUnwrap(fixture.editing.overlay).brush,"Display text cannot turn an edit into a brush")
        fixture.editing.movePreview(to: BlockPosition(x: 8,y: 2,z: 2))
        fixture.editing.setPlacement(blocks: false)
        XCTAssertEqual(fixture.editing.preview?.selection,selection)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        XCTAssertNil(fixture.editing.preview,"Keep placing only retains actual placements")
        let changed = try await fixture.document.column(point.column)
        XCTAssertEqual(changed?.sections[0]?.state(2,2,2),glass)
        let history = await fixture.document.history()
        XCTAssertEqual(history.entries.count,1)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = try await fixture.document.column(point.column)
        XCTAssertEqual(undone?.sections[0]?.state(2,2,2).name,"minecraft:stone")
        await fixture.editing.finish(persistSelection: false)
    }

    func testStructureGrowthUsesDocumentLimitsAndOneUndo() async throws {
        let fixture = try ProposalFixture(structure: true)
        defer { fixture.remove() }
        try await fixture.document.restore()
        let initial = try XCTUnwrap(fixture.source?.bounds)
        let extent = BlockSelection(BlockPosition(x: -1,y: -1,z: -1),BlockPosition(x: 1025,y: 2,z: 2))
        XCTAssertThrowsError(try extent.validateEdit())
        fixture.editing.select(extent)
        fixture.editing.growStructure()
        XCTAssertEqual(fixture.editing.preview?.selection,extent)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let grown = await fixture.document.bounds
        XCTAssertEqual(grown,extent)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = await fixture.document.bounds
        XCTAssertEqual(undone,initial)
        await fixture.editing.finish(persistSelection: false)
    }

    func testEmptyColumnRecoveryUsesCompletePlanAndArchivesOnlyAfterApply() async throws {
        let fixture = try ProposalFixture()
        defer { fixture.remove() }
        try await fixture.document.restore()
        let point = BlockPosition(x: 32,y: 64,z: 32)
        fixture.editing.choose(point,extending: false)
        fixture.editing.createColumns()
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let created = try await fixture.document.column(point.column)
        XCTAssertNotNil(created)
        let kept = fixture.root.appendingPathComponent("kept.json")
        try FileManager.default.copyItem(at: fixture.draft.file,to: kept)
        let current = fixture.makeEditor(name: "current")
        try await current.document.restore()
        current.recoverPreserved(PreservedDraft(file: kept,date: Date(),actions: 1))
        await current.settleCurrentAction()
        XCTAssertNotNil(current.preview)
        XCTAssertTrue(try XCTUnwrap(current.preview).validatedEdits().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        current.apply()
        await current.waitForAction()
        let recovered = try await current.document.column(point.column)
        XCTAssertNotNil(recovered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.deletingPathExtension().appendingPathExtension("recovered").path))
        let history = await current.document.history()
        XCTAssertEqual(history.entries.count,1)
        current.undo()
        await current.waitForAction()
        let undone = try await current.document.column(point.column)
        XCTAssertNil(undone)
        await current.finish(persistSelection: false)
        await fixture.editing.finish(persistSelection: false)
    }
}

@MainActor private final class ProposalFixture {
    let root: URL
    let world: URL
    let source: StructureSource?
    let draft: DocumentDraft
    let document: WorldDocument
    let editing: EditingSession

    init(structure: Bool = false) throws {
        root = try makeTestWorld()
        if structure {
            world = root.appendingPathComponent("structure.nbt")
            let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 2),palette: [BlockState.air],indices: [UInt32](repeating: 0,count: 8),objects: [])
            try StructureFormat.write(value,to: world)
            source = try StructureSource(file: world)
        } else {
            world = root
            source = nil
            let metadata = NBT.compound(["Data":.compound(["DataVersion":.int(3955)])])
            try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: root.appendingPathComponent("level.dat"))
        }
        let store = WorldStore(world: world,structure: source)
        draft = DocumentDraft(world: world,directory: root.appendingPathComponent("draft"))
        document = WorldDocument(world: world,draft: draft,bounds: source?.bounds,persistence: source.map(DocumentPersistence.structure) ?? DocumentPersistence.world(world)) { try await store.documentSource($0) }
        editing = EditingSession(document: document,structure: source) { _ in }
    }

    func makeEditor(name: String) -> EditingSession {
        let store = WorldStore(world: world,structure: source)
        let draft = DocumentDraft(world: world,directory: root.appendingPathComponent(name))
        let document = WorldDocument(world: world,draft: draft,bounds: source?.bounds,persistence: source.map(DocumentPersistence.structure) ?? DocumentPersistence.world(world)) { try await store.documentSource($0) }
        return EditingSession(document: document,structure: source) { _ in }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
