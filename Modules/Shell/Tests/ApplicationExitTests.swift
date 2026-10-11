import TestSupport
import Editing
import Voxel
import Meshing
import MapsCore
import WorldModel
import Formats
import Assets
import Document
import WorldFiles
@testable import WorldModel
import XCTest
@testable import Shell

@MainActor final class ApplicationExitTests: XCTestCase {
    func testSaveAndQuitKeepsDocumentsWhileAWorkshopReplacementIsPending() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open(); try await scenario.editDocuments()
        let root = scenario.session,child = try XCTUnwrap(root.workshop.editor),editing = try XCTUnwrap(child.editing)
        try await editing.saveAccepted(refreshView: false)
        let gate = DispatchSemaphore(value: 0); defer { gate.signal() }
        let started = expectation(description: "Workshop file action held"),files = editing.files
        editing.fileAction("Preparing replacement…") {
            _ = try await files.run { started.fulfill(); gate.wait(); return true }
        }
        await fulfillment(of: [started],timeout: 5)
        let replacement = scenario.player.world.appendingPathComponent("replacement.nbt")
        let replacing = Task { try await root.workshop.create(StructureFormat.read(scenario.structure),to: replacement) }
        for _ in 0..<200 where !root.workshop.busy { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(root.workshop.busy)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.request(); child.exit.quit(save: true)
        XCTAssertFalse(root.exit.busy); XCTAssertFalse(root.closing); XCTAssertFalse(child.closing)
        XCTAssertTrue(root.exit.error.contains("workspace to finish"))
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1,y: 1,z: 1))?.name,"minecraft:stone")
        gate.signal(); try await replacing.value
        await root.workshop.waitUntilReady()
        XCTAssertFalse(root.workshop.busy)
        XCTAssertFalse(root.workshop.editor === child); XCTAssertTrue(child.closing)
        XCTAssertEqual(try StructureFormat.read(replacement).state(.zero),ExitScenario.gold)
        root.exit.continueEditing(); root.exit.quit(save: true); await root.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        try scenario.verifySavedDocuments()
        await root.shutdown()
    }

    func testWorkshopExitSavesTheWorldStructureAndLocalPlayer() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open()
        let child = try XCTUnwrap(scenario.session.workshop.editor)
        XCTAssertTrue(child.exit === scenario.session.exit)
        try await scenario.editDocuments()
        scenario.session.players.text = try SNBT.encode(scenario.player.updated)
        var terminations = 0
        scenario.session.exit.terminate = { terminations += 1 }
        child.exit.request()
        XCTAssertEqual(child.sheet,.exit)
        child.exit.quit(save: true)
        XCTAssertTrue(child.exit.busy)
        XCTAssertFalse(EditorCommand.save.enabled(in: child))
        XCTAssertFalse(EditorCommand.undo.enabled(in: scenario.session))
        await child.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        XCTAssertTrue(scenario.session.closing); XCTAssertTrue(child.closing)
        XCTAssertFalse(child.exit.busy)
        try scenario.verifySavedDocuments()
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player,scenario.player.updated)
        await scenario.session.shutdown()
    }

    func testFailedWorkshopSaveKeepsBothDocumentsAndAllowsRetry() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open(); try await scenario.editDocuments()
        let root = scenario.session,child = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(child.editing)
        let lease = try SaveLease(document: scenario.structure,isWorld: false)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.request(); child.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations,0)
        XCTAssertFalse(root.closing); XCTAssertFalse(child.closing)
        XCTAssertFalse(root.exit.busy); XCTAssertFalse(child.exit.error.isEmpty)
        let unsaved = await editing.needsSaving()
        XCTAssertTrue(unsaved)
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        lease.release()
        child.exit.continueEditing()
        XCTAssertNil(root.sheet); XCTAssertNil(child.sheet)
        XCTAssertTrue(root.exit.error.isEmpty)
        child.exit.quit(save: true); await root.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        try scenario.verifySavedDocuments()
        await root.shutdown()
    }

    func testPlayerInputAfterItsSaveKeepsTheApplicationOpenUntilRetry() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open(); try await scenario.editDocuments()
        let root = scenario.session,editing = try XCTUnwrap(root.editing)
        root.players.text = try SNBT.encode(scenario.player.updated)
        let gate = DispatchSemaphore(value: 0); defer { gate.signal() }
        let holding = try await hold(editing.document,with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        root.exit.quit(save: true)
        try await waitForSave(editing)
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player,scenario.player.updated)
        let newer = try NBTPath(components: [.key("CustomPlayer")]).replacing(in: scenario.player.updated,with: .long(43))
        root.players.text = try SNBT.encode(newer)
        gate.signal(); _ = try await holding.value; await root.exit.waitForSaving()
        XCTAssertEqual(terminations,0); XCTAssertFalse(root.closing)
        XCTAssertTrue(root.players.hasUnsavedChanges)
        XCTAssertEqual(try SNBT.decode(root.players.text),newer)
        XCTAssertTrue(root.exit.error.contains("New changes"))
        root.exit.quit(save: true); await root.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player,newer)
        await root.shutdown()
    }

    func testWorldEditWhileTheWorkshopSavesRemainsUnsavedAndCanBeRetried() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open(); try await scenario.editDocuments()
        let root = scenario.session,child = try XCTUnwrap(root.workshop.editor)
        let world = try XCTUnwrap(root.editing),structure = try XCTUnwrap(child.editing)
        let gate = DispatchSemaphore(value: 0); defer { gate.signal() }
        let holding = try await hold(structure.document,with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.quit(save: true)
        try await waitForSave(structure)
        let point = BlockPosition(x: 2,y: 1,z: 1)
        _ = try await world.document.fill(BlockSelection(point,point),with: ExitScenario.gold,id: UUID())
        await world.refreshStatus()
        root.open(scenario.structure,preparedMaterials: scenario.materials)
        await root.workshop.close()
        XCTAssertTrue(root.editing === world); XCTAssertTrue(root.workshop.editor === child)
        XCTAssertNil(root.openingStage)
        gate.signal(); _ = try await holding.value; await root.exit.waitForSaving()
        XCTAssertEqual(terminations,0); XCTAssertFalse(root.closing)
        let unsaved = await world.needsSaving()
        XCTAssertTrue(unsaved)
        XCTAssertTrue(root.exit.error.contains("New changes"))
        XCTAssertEqual(try scenario.readWorld(point)?.name,"minecraft:stone")
        child.exit.quit(save: true); await root.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        XCTAssertEqual(try scenario.readWorld(point),ExitScenario.gold)
        await root.shutdown()
    }

    func testImmediateWorkshopQuitStopsBothDocumentsAndSkipsFurtherSaves() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open(); try await scenario.editDocuments()
        let root = scenario.session,child = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(root.editing),structure = try XCTUnwrap(child.editing)
        let original = try Data(contentsOf: scenario.structure)
        let gate = DispatchSemaphore(value: 0); defer { gate.signal() }
        let holding = try await hold(editing.document,with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.quit(save: true)
        try await waitForSave(editing)
        child.exit.quit(save: false); root.exit.quit(save: false)
        XCTAssertEqual(terminations,1)
        XCTAssertTrue(root.closing); XCTAssertTrue(child.closing)
        XCTAssertTrue(editing.busy); XCTAssertTrue(structure.busy)
        XCTAssertFalse(root.exit.busy)
        root.open(scenario.structure,preparedMaterials: scenario.materials)
        gate.signal(); _ = try await holding.value; await root.exit.waitForSaving()
        XCTAssertEqual(terminations,1)
        XCTAssertEqual(try Data(contentsOf: scenario.structure),original)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1,y: 1,z: 1)),.air)
        await root.shutdown()
    }

    func testClosingOnlyTheWorkshopLeavesApplicationExitAvailable() async throws {
        let scenario = try ExitScenario(); defer { scenario.remove() }
        try await scenario.open()
        let root = scenario.session,child = try XCTUnwrap(root.workshop.editor),exit = root.exit
        await root.workshop.close()
        XCTAssertNil(root.workshop.editor)
        XCTAssertTrue(child.closing); XCTAssertFalse(root.closing); XCTAssertFalse(exit.closed)
        root.exit.request(); XCTAssertEqual(root.sheet,.exit)
        root.exit.continueEditing(); XCTAssertNil(root.sheet)
        root.open(scenario.player.world,preparedMaterials: scenario.materials)
        await root.waitForOpening()
        XCTAssertNotNil(root.editing,root.details); XCTAssertTrue(root.exit === exit)
        await root.shutdown()
    }

    private func hold(_ document: WorldDocument,with gate: DispatchSemaphore) async throws -> Task<Bool,Error> {
        let started = expectation(description: "Document writer held"),files = await document.files
        let holding = Task { try await files.run { started.fulfill(); gate.wait(); return true } }
        await fulfillment(of: [started],timeout: 5)
        return holding
    }

    private func waitForSave(_ editing: EditingSession) async throws {
        for _ in 0..<2000 where editing.statusModel.saveProgress == nil { try await Task.sleep(for: .milliseconds(5)) }
        _ = try XCTUnwrap(editing.statusModel.saveProgress,"Save did not reach the document writer")
    }
}

@MainActor private final class ExitScenario {
    static let gold = BlockState(name: "minecraft:gold_block",properties: [:])
    let player: PlayerSaveScenario
    let session: DocumentSession
    let structure: URL
    let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])

    init() throws {
        player = try PlayerSaveScenario(nested: true)
        structure = player.world.appendingPathComponent("workshop.nbt")
        session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",player.world.appendingPathComponent("drafts").path]))
    }

    func open() async throws {
        session.open(player.world,preparedMaterials: materials); await session.waitForOpening()
        _ = try XCTUnwrap(session.editing,session.details)
        await session.players.reload(); session.players.choose(player.player.id)
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(2,2,2),palette: [.air,BlockState(name: "minecraft:stone",properties: [:])],
                                   indices: [1,0,0,0,0,0,0,0],objects: [])
        try await session.workshop.create(value,to: structure)
        await session.workshop.waitUntilReady()
        _ = try XCTUnwrap(session.workshop.editor?.editing,session.workshop.editor?.details ?? "No workshop")
    }

    func editDocuments() async throws {
        let world = try XCTUnwrap(session.editing),child = try XCTUnwrap(session.workshop.editor?.editing)
        let point = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await world.document.fill(BlockSelection(point,point),with: .air,id: UUID())
        _ = try await child.document.fill(BlockSelection(.zero,.zero),with: Self.gold,id: UUID())
        await world.refreshStatus(); await child.refreshStatus()
    }

    func readWorld(_ point: BlockPosition) throws -> BlockState? {
        try AnvilReader(world: player.world).read(point.column)?.sections[point.section]?.state(point.x&15,point.y&15,point.z&15)
    }

    func verifySavedDocuments() throws {
        XCTAssertEqual(try readWorld(.init(x: 1,y: 1,z: 1)),.air)
        XCTAssertEqual(try StructureFormat.read(structure).state(.zero),Self.gold)
    }

    func remove() { player.remove() }
}
