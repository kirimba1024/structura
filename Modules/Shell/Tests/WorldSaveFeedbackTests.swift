import AppKit
import Document
import Editing
import Formats
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
@testable import Shell

@MainActor final class WorldSaveFeedbackTests: XCTestCase {
    func testLockedWorldWarnsAtOpenAndKeepsEditsUntilSaveCanBeRetried() async throws {
        let world = try makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let sessionFile = world.appendingPathComponent("session.lock"),lockBytes = Data([1,2,3])
        try lockBytes.write(to: sessionFile)
        let game = try GameLock(file: sessionFile)
        defer { game.stop() }
        let session = try await open(world)
        let editing = try XCTUnwrap(session.editing,session.details)
        let warning = try XCTUnwrap(editing.saveNotice)
        XCTAssertTrue(warning.contains("Close this world in Minecraft"),warning)
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,warning)
        XCTAssertTrue(game.process.isRunning)
        XCTAssertThrowsError(try SaveLease(document: world,isWorld: true))
        let region = world.appendingPathComponent("region/r.0.0.mca"),before = try Data(contentsOf: region)
        let point = BlockPosition(x: 1,y: 1,z: 1),glass = BlockState(name: "minecraft:glass",properties: [:])
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: glass,id: id) }
        await editing.waitForAction()
        EditorCommand.save.perform(in: session); await editing.waitForAcceptedWrites()
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(editing.saveNotice,warning)
        XCTAssertEqual(try Data(contentsOf: region),before)
        XCTAssertEqual(try Data(contentsOf: sessionFile),lockBytes)
        editing.perform { _,_ in throw WorldError.invalid("This edit is unavailable. Review the current selection.") }
        await editing.waitForAction()
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,editing.statusModel.actionError)
        XCTAssertEqual(editing.saveNotice,warning)
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: glass,id: id) }
        await editing.waitForAction()
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,warning)
        game.stop()
        EditorCommand.save.perform(in: session); await editing.waitForAcceptedWrites()
        XCTAssertNil(editing.saveNotice)
        XCTAssertFalse(editing.hasUnsavedChanges,editing.statusModel.fileMessage)
        XCTAssertEqual(try AnvilReader(world: world).read(point.column)?.sections[0]?.state(1,1,1),glass)
        XCTAssertNotNil(editing.statusModel.savedMessage)
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,editing.statusModel.fileMessage)
        editing.perform { document,id in try await document.fill(BlockSelection(point,point),with: .air,id: id) }
        await editing.waitForAction()
        XCTAssertNil(editing.statusModel.savedMessage)
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,editing.selectionSummary)
        await session.shutdown()
    }

    func testConflictKeepsBothVersionsAndOffersSelectionExportWithoutClearingTheFailure() async throws {
        let world = try makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let session = try await open(world),editing = try XCTUnwrap(session.editing,session.details)
        let point = BlockPosition(x: 1,y: 1,z: 1),area = BlockSelection(point,point)
        let gold = BlockState(name: "minecraft:gold_block",properties: [:])
        editing.select(area)
        editing.perform { document,id in try await document.fill(area,with: gold,id: id) }
        await editing.waitForAction()
        let source = try XCTUnwrap(AnvilReader(world: world).source(point.column))
        var reader = NBTReader(try AnvilReader.payload(source))
        var fields = try SaveWorldFixture.fields(reader.read())
        fields["LastUpdate"] = .long(12322); fields["external"] = .long(9_007_199_254_740_993)
        try AnvilWriter.write([point.column:NBTWriter.encode(.compound(fields))],to: world.appendingPathComponent("region"))
        let region = world.appendingPathComponent("region/r.0.0.mca"),external = try Data(contentsOf: region)
        EditorCommand.save.perform(in: session); await editing.waitForAcceptedWrites()
        let notice = try XCTUnwrap(editing.saveNotice)
        XCTAssertTrue(notice.contains("world changed"),notice)
        XCTAssertEqual(WorkspaceToolbar(session: session,editing: editing).statusText,notice)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(try Data(contentsOf: region),external)
        let exported = world.appendingPathComponent("My changes.nbt")
        editing.exportSelection(to: exported); await editing.waitForAcceptedWrites()
        XCTAssertEqual(try StructureFormat.read(exported).state(.zero),gold)
        XCTAssertEqual(editing.saveNotice,notice)
        XCTAssertTrue(editing.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: region),external)
        await session.shutdown()
    }

    private func makeWorld() throws -> URL {
        let world = try makeTestWorld()
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3955),"SpawnX":.int(8),"SpawnY":.int(30),"SpawnZ":.int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        return world
    }

    private func open(_ world: URL) async throws -> DocumentSession {
        let session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",world.appendingPathComponent("logs").path]))
        session.open(world,preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        session.startSelecting()
        return session
    }
}

private final class GameLock {
    let process = Process()
    private let input = Pipe()

    init(file: URL) throws {
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3","-u","-c","""
            import fcntl, sys
            with open(sys.argv[1], 'r+b') as file:
                fcntl.lockf(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                print('locked', flush=True)
                sys.stdin.read()
            """,file.path]
        process.standardInput = input; process.standardOutput = output; process.standardError = output
        try process.run()
        let ready = output.fileHandleForReading.readData(ofLength: 7)
        guard ready == Data("locked\n".utf8) else {
            stop()
            throw WorldError.invalid("Unable to establish the test Minecraft lock")
        }
    }

    func stop() {
        if process.isRunning { process.terminate(); process.waitUntilExit() }
    }

    deinit { stop() }
}
