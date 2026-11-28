import AppKit
import Assets
import DataUI
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class WindowDialogsTests: XCTestCase {
    func testStructureFormatsKeepTheirNamesOrderAndTypedExtensions() {
        XCTAssertEqual(
            SaveFormat.structures.map(\.title),
            [
                "Sponge schematic (.schem)", "Structure block (.nbt)", "Litematica (.litematic)",
                "Bedrock structure (.mcstructure)", "SNBT text (.snbt)", "MCEdit legacy (.schematic)",
            ])
        XCTAssertEqual(SaveFormat.structures.map(\.fileExtension), ["schem", "nbt", "litematic", "mcstructure", "snbt", "schematic"])
        XCTAssertEqual(Set(SaveFormat.structures.map(\.fileExtension)), Set(StructureFileFormat.allCases.map(\.rawValue)))
    }

    @MainActor func testSparseStructureExportPickerOnlyOffersFormatsThatPreserveOmittedBlocks() async {
        let shown = expectation(description: "Export format picker shown")
        let dialogs = WindowDialogs { window, finish in
            defer {
                finish(.cancel)
                shown.fulfill()
            }
            guard let panel = window as? NSSavePanel, let row = panel.accessoryView as? NSStackView,
                let formats = row.arrangedSubviews.compactMap({ $0 as? NSPopUpButton }).first
            else {
                return XCTFail("Expected an export format picker")
            }
            XCTAssertEqual(formats.itemTitles, ["Structure block (.nbt)", "Bedrock structure (.mcstructure)", "SNBT text (.snbt)"])
            XCTAssertEqual(panel.nameFieldStringValue, "Selection.nbt")
        }
        let result = await WorkspaceFiles.choose(.structure(name: "Selection", sparse: true), using: dialogs, preferences: nil)
        XCTAssertNil(result)
        await fulfillment(of: [shown], timeout: 5)
    }

    @MainActor private final class Answer {
        var response = NSApplication.ModalResponse.alertThirdButtonReturn
        var presentations = 0
    }

    private static func makeWorld() throws -> URL {
        let world = try makeTestWorld()
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        return world
    }
    @MainActor func testMissingWindowCancelsWithoutStartingAModalLoop() async {
        let response = await WindowDialogs().response(to: NSAlert())
        XCTAssertEqual(response, .cancel)
    }

    @MainActor func testCancellationAndLateRepliesCannotCompleteAnotherDialog() async throws {
        let firstShown = expectation(description: "First sheet requested")
        let nextShown = expectation(description: "Next sheet requested")
        var callbacks: [WindowDialogs.Completion] = []
        let dialogs = WindowDialogs { _, completion in
            callbacks.append(completion)
            (callbacks.count == 1 ? firstShown : nextShown).fulfill()
        }
        let first = Task { await dialogs.response(to: NSAlert()) }
        await fulfillment(of: [firstShown], timeout: 5)
        let duplicate = await dialogs.response(to: NSAlert())
        XCTAssertEqual(duplicate, .cancel)
        XCTAssertEqual(callbacks.count, 1)
        first.cancel()
        let cancelled = await first.value
        XCTAssertEqual(cancelled, .cancel)
        let next = Task { await dialogs.response(to: NSAlert()) }
        await fulfillment(of: [nextShown], timeout: 5)
        callbacks[0](.alertFirstButtonReturn)
        callbacks[1](.alertSecondButtonReturn)
        let response = await next.value
        XCTAssertEqual(response, .alertSecondButtonReturn)
        callbacks[1](.alertFirstButtonReturn)
    }

    @MainActor func testExplicitRetirementReleasesASuspendedDialog() async {
        let shown = expectation(description: "Sheet requested")
        var completion: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, callback in
            completion = callback
            shown.fulfill()
        }
        let request = Task { await dialogs.response(to: NSAlert()) }
        await fulfillment(of: [shown], timeout: 5)
        dialogs.cancel()
        let response = await request.value
        XCTAssertEqual(response, .cancel)
        completion?(.alertFirstButtonReturn)
    }

    @MainActor func testSaveCancelAndDiscardKeepTheirDocumentMeaning() async throws {
        let world = try Self.makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: region)
        let answer = Answer()
        let dialogs = WindowDialogs { _, completion in completion(answer.response) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]), dialogs: dialogs)
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        let selection = BlockSelection(point, point)
        _ = try await editing.document.fill(selection, with: BlockState.air, id: UUID())
        let cancelled = await session.confirmClose()
        XCTAssertFalse(cancelled)
        var state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        XCTAssertEqual(try Data(contentsOf: region), original)
        answer.response = .alertSecondButtonReturn
        let discarded = await session.confirmClose()
        XCTAssertTrue(discarded)
        state = await editing.document.status()
        XCTAssertFalse(state.isDirty)
        XCTAssertEqual(try Data(contentsOf: region), original)
        _ = try await editing.document.fill(selection, with: BlockState.air, id: UUID())
        answer.response = .alertFirstButtonReturn
        let saved = await session.confirmClose()
        XCTAssertTrue(saved)
        state = await editing.document.status()
        XCTAssertFalse(state.isDirty)
        let reopened = try AnvilReader(world: world).read(point.column)
        XCTAssertEqual(reopened?.sections[0]?.state(1, 1, 1), BlockState.air)
        await session.shutdown()
    }

    @MainActor func testReopeningRejectsALateDiscardFromTheOldDocument() async throws {
        let world = try Self.makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let shown = expectation(description: "Save confirmation requested")
        var completion: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, callback in
            completion = callback
            shown.fulfill()
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]), dialogs: dialogs)
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        let confirmation = Task { await session.confirmClose() }
        await fulfillment(of: [shown], timeout: 5)
        session.open(world.appendingPathComponent("missing-world"))
        completion?(.alertSecondButtonReturn)
        let accepted = await confirmation.value
        XCTAssertFalse(accepted)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        await session.shutdown()
    }

    @MainActor func testDiscardDoesNotEraseEditsMadeWhileConfirmationWasOpen() async throws {
        let world = try Self.makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let shown = expectation(description: "Save confirmation requested")
        var completion: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, callback in
            completion = callback
            shown.fulfill()
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]), dialogs: dialogs)
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let first = BlockPosition(x: 1, y: 1, z: 1)
        let second = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(first, first), with: BlockState.air, id: UUID())
        let confirmation = Task { await session.confirmClose() }
        await fulfillment(of: [shown], timeout: 5)
        _ = try await editing.document.fill(BlockSelection(second, second), with: BlockState.air, id: UUID())
        completion?(.alertSecondButtonReturn)
        let accepted = await confirmation.value
        XCTAssertFalse(accepted)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        XCTAssertEqual(state.revision, 2)
        let column = try await editing.document.column(first.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1), BlockState.air)
        XCTAssertEqual(column?.sections[0]?.state(2, 1, 1), BlockState.air)
        await session.shutdown()
    }

    @MainActor func testSaveFailureKeepsTheDocumentOpenAndUnsaved() async throws {
        let world = try Self.makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let answer = Answer()
        answer.response = .alertFirstButtonReturn
        let dialogs = WindowDialogs { _, completion in
            answer.presentations += 1
            completion(answer.response)
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]), dialogs: dialogs)
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        let lease = try SaveLease(document: world, isWorld: true)
        defer { lease.release() }
        let accepted = await session.confirmClose()
        XCTAssertFalse(accepted)
        XCTAssertEqual(answer.presentations, 2)
        XCTAssertTrue(session.editing === editing)
        XCTAssertFalse(session.closing)
        XCTAssertFalse(session.issues.issues.isEmpty)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        let column = try AnvilReader(world: world).read(point.column)
        XCTAssertEqual(column?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        await session.shutdown()
    }

    @MainActor func testShutdownDoesNotWaitForAPendingSaveConfirmation() async throws {
        let world = try Self.makeWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let shown = expectation(description: "Save confirmation requested")
        var completion: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, callback in
            completion = callback
            shown.fulfill()
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("draft").path]), dialogs: dialogs)
        session.open(world)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await editing.document.fill(BlockSelection(point, point), with: BlockState.air, id: UUID())
        let confirmation = Task { await session.confirmClose() }
        await fulfillment(of: [shown], timeout: 5)
        await session.shutdown()
        completion?(.alertFirstButtonReturn)
        let accepted = await confirmation.value
        XCTAssertFalse(accepted)
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
    }

    @MainActor func testRetirementBeforePresentationSkipsAQueuedExportDialog() async {
        let shown = expectation(description: "Retired export must not present a sheet")
        shown.isInverted = true
        let dialogs = WindowDialogs { _, completion in
            shown.fulfill()
            completion(.cancel)
        }
        let generation = dialogs.generation
        let choice = Task {
            await FormatSavePanel.choose(
                dialogs: dialogs, generation: generation, name: "Selection", formats: SaveFormat.structures, message: "Export structure")
        }
        dialogs.cancel()
        let file = await choice.value
        XCTAssertNil(file)
        await fulfillment(of: [shown], timeout: 0.1)
    }

    @MainActor func testSelectionReadCannotOpenAModelExportAfterRetirement() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let shown = expectation(description: "Retired selection must not present an export sheet")
        shown.isInverted = true
        let dialogs = WindowDialogs { _, completion in
            shown.fulfill()
            completion(.cancel)
        }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let editing = EditingSession(
            document: document, chooseFile: { request in await WorkspaceFiles.choose(request, using: dialogs, preferences: nil) },
            cancelFileChoice: { dialogs.cancel() }
        ) { _ in }
        editing.exportMaterials = MaterialLibrary(textures: [], layers: [:])
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.select(BlockSelection(point, point))
        editing.exportModel()
        editing.retire()
        await editing.finish()
        await fulfillment(of: [shown], timeout: 0.1)
    }
}
