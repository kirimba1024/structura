import Assets
import Concurrency
import DataEditing
import Document
import Editing
import Formats
import MapsCore
import Meshing
import Observation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class ApplicationExitTests: XCTestCase {
    func testSaveInQuitDialogWritesAndKeepsTheDialogOpen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        session.exit.request()
        session.exit.saveFiles()
        await session.exit.waitForSaving()
        XCTAssertEqual(terminations, 0)
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.exit.hasUnsavedDocumentChanges)
        XCTAssertTrue(session.exit.error.isEmpty)
        XCTAssertEqual(try StructureFormat.read(fixture.file).state(point), glass)
        session.exit.quit(save: false)
        XCTAssertEqual(terminations, 1)
        await session.shutdown()
    }

    func testReloadKeepsOpenRawUntilExitSaveWritesOnlyThatProfile() async throws {
        let profile = try PlayerSaveScenario(nested: false, rich: true)
        defer { profile.remove() }
        let region = profile.world.appendingPathComponent("region/r.0.0.mca")
        let terrain = try Data(contentsOf: region)
        let options = try LaunchOptions(["--no-cache", "--logs", profile.world.appendingPathComponent("logs").path])
        let session = DocumentSession(options: options)
        session.open(profile.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        let chosen = await session.players.choose(profile.player.id)
        XCTAssertTrue(chosen)
        session.openPlayerDataEditor(tab: .nbt)
        XCTAssertEqual(session.dataEditor?.playerID, profile.player.id)

        let invalid = "{Inventory:"
        session.players.text = invalid
        let secondID = "22345678-1234-1234-1234-123456789abc"
        let second = profile.file.deletingLastPathComponent().appendingPathComponent(secondID + ".dat")
        try profile.original.write(to: second)
        session.sheet = .players
        await session.reloadPlayers()
        XCTAssertTrue(session.players.profiles.contains { $0.id == secondID })
        XCTAssertEqual(session.players.chosen, profile.player.id)
        XCTAssertEqual(session.dataEditor?.playerID, profile.player.id)
        XCTAssertTrue(session.players.text.utf8.elementsEqual(invalid.utf8))
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertTrue(session.players.pendingProfiles.isEmpty)
        session.exit.request()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertTrue(session.exit.hasUnsavedDocumentChanges)
        XCTAssertEqual(session.application.pendingChanges.map(\.detail), ["Unapplied player changes · " + profile.world.lastPathComponent])
        session.exit.saveFiles()
        await session.exit.waitForSaving()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.exit.error.isEmpty)
        XCTAssertEqual(session.players.text, invalid)
        XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)

        session.exit.continueEditing()
        XCTAssertNil(session.sheet)
        XCTAssertEqual(session.dataEditor?.playerID, profile.player.id)
        XCTAssertEqual(session.players.text, invalid)
        session.players.text = try SNBT.encode(profile.updated)
        session.exit.request()
        XCTAssertTrue(session.exit.hasUnsavedDocumentChanges)
        session.exit.saveFiles()
        await session.exit.waitForSaving()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertTrue(session.exit.error.isEmpty)
        XCTAssertTrue(session.application.pendingChanges.isEmpty)
        try profile.verify()
        XCTAssertEqual(try Data(contentsOf: region), terrain)
        XCTAssertEqual(try Data(contentsOf: second), profile.original)

        session.exit.continueEditing()
        session.players.text = invalid
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        session.exit.request()
        session.exit.quit(save: false)
        await session.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        try profile.verify()
        await session.shutdown()
    }

    func testCancellingFirstSaveReturnsToQuitWithoutCancellationError() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        root.workshop.createEmpty()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        root.exit.request()
        root.exit.saveFiles()
        await root.exit.waitForSaving()
        XCTAssertFalse(root.exit.closed)
        XCTAssertEqual(child.sheet, .exit)
        XCTAssertTrue(root.exit.error.isEmpty)
        XCTAssertTrue(child.editing === editing)
        XCTAssertTrue(editing.isNewStructure)
        await root.shutdown()
    }

    func testExitKeepsTheCurrentTemplateAndRejectsHiddenReplacements() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.count.edit("bad")
        individual.choose("minecraft:apple", kind: .item, in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        XCTAssertTrue(individual.message.contains("discard"))
        XCTAssertEqual(session.exit.modifiedTemplates.map(\.id), [draft.id])
        XCTAssertEqual(session.application.pendingChanges.count, 1)
        individual.editorShown = true
        individual.editorTab = .nbt
        session.exit.request()
        var terminations = 0
        session.exit.terminate = { terminations += 1 }
        session.exit.quit(save: true)
        XCTAssertEqual(terminations, 0)
        XCTAssertTrue(session.exit.error.contains("explicit discard"))
        session.exit.continueEditing()
        XCTAssertNil(session.sheet)
        XCTAssertTrue(session.templateFieldsShown)
        XCTAssertTrue(individual.editorShown)
        XCTAssertTrue(individual.draft === draft)
        XCTAssertEqual(draft.count.text, "bad")
        individual.discardTemplate(in: session)
        XCTAssertNil(individual.draft)
        XCTAssertTrue(session.exit.modifiedTemplates.isEmpty)
        individual.choose("minecraft:apple", kind: .item, in: session)
        await individual.waitUntilIdle()
        XCTAssertEqual(individual.draft?.identifier, "minecraft:apple")
        session.exit.quit(save: false, discardTemplates: true)
        XCTAssertEqual(terminations, 1)
        await session.shutdown()
    }

    func testSaveFilesAndExplicitlyDiscardTemplatesStillSavesDocumentsAndProfiles() async throws {
        let scenario = try ExitScenario(nested: false)
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.activeEditor)
        root.players.text = try SNBT.encode(scenario.player.updated)
        child.openTemplateFields()
        child.individual.choose("minecraft:diamond", kind: .item, in: child)
        await child.individual.waitUntilIdle()
        let draft = try XCTUnwrap(child.individual.draft)
        draft.count.edit("17")
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        root.exit.request()
        root.exit.quit(save: true, discardTemplates: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1, root.exit.error)
        try scenario.verifySavedDocuments()
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player, scenario.player.updated)
        XCTAssertEqual(draft.count.text, "17")
        await root.shutdown()
    }

    func testReviewingATemplateKeepsAValidQuantityUnapplied() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        let text = draft.value.text
        draft.count.edit("17")
        individual.choose("minecraft:apple", kind: .item, in: session)
        await individual.waitUntilIdle()
        let entry = try XCTUnwrap(session.application.pendingChanges.first { $0.id == .template(draft.id) })
        entry.review(in: session)
        await individual.waitUntilIdle()
        XCTAssertTrue(individual.draft === draft)
        XCTAssertEqual(draft.value.text, text)
        XCTAssertEqual(draft.count.text, "17")
        XCTAssertTrue(draft.count.hasChanges)
        XCTAssertEqual(try XCTUnwrap(session.editing).statusModel.history.worldActions, 0)
        await session.shutdown()
    }

    func testAnOldPendingCopyEntryCannotOpenAReplacementWorkshop() async throws {
        let scenario = try ExitScenario(nested: false)
        defer { scenario.remove() }
        try await scenario.open()
        let root = scenario.session
        let old = try XCTUnwrap(root.workshop.editor?.editing)
        _ = try await old.document.fill(BlockSelection(.zero, .zero), with: ExitScenario.gold, id: UUID())
        await old.refreshStatus()
        let entry = try XCTUnwrap(root.application.pendingChanges.first)
        try await old.saveAccepted()
        let replacement = scenario.player.world.appendingPathComponent("next.nbt")
        try StructureFormat.write(StructureFormat.read(scenario.structure), to: replacement)
        try await root.workshop.openForEditing(replacement)
        let child = try XCTUnwrap(root.workshop.activeEditor)
        child.showWorld()
        XCTAssertNil(entry.review(in: root))
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.workshop.editor === child)
        await root.shutdown()
    }

    func testAnOldPendingProfileEntryCannotOpenTheSameUUIDFromAnotherWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let first = try PlayerSaveScenario(nested: false)
        defer { first.remove() }
        let second = try PlayerSaveScenario(nested: false)
        defer { second.remove() }
        await fixture.open()
        let session = fixture.session
        let players = session.players
        players.world = first.world
        await players.reload()
        await players.choose(first.player.id)
        players.text = try SNBT.encode(first.updated)
        let entry = try XCTUnwrap(session.application.pendingChanges.first)
        players.world = second.world
        await players.reload()
        await players.choose(second.player.id)
        players.text = try SNBT.encode(second.updated)
        let text = players.text
        XCTAssertNil(entry.review(in: session))
        XCTAssertNil(session.sheet)
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(players.text, text)
        XCTAssertEqual(try Data(contentsOf: first.file), first.original)
        XCTAssertEqual(try Data(contentsOf: second.file), second.original)
        await session.shutdown()
    }

    func testCancellingExitRestoresCursorWithoutHeldMovement() async throws {
        let scenario = try ExitInputScenario(looking: false)
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        await scenario.verify(in: self)
        await scenario.fixture.session.shutdown()
    }

    func testCancellingExitRestoresFlyWithoutHeldMovement() async throws {
        let scenario = try ExitInputScenario(looking: true)
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        await scenario.verify(in: self)
        await scenario.fixture.session.shutdown()
    }

    func testCancellingExitInCopyDataKeepsTheFormInputAndDoesNotFocusTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        let sourceBytes = try Data(contentsOf: fixture.file)
        let sourceDocument = original.document
        original.choose(point, extending: false)
        await original.waitForSelection()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertFalse(editing.document === sourceDocument)
        editing.choose(.zero, extending: false)
        await editing.waitForSelection()
        child.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        let context = try XCTUnwrap(child.dataEditor)
        editing.objectModel.objectNBT = try SNBT.encode(try NBTPath("CustomChest").replacing(in: SNBT.decode(editing.objectModel.objectNBT), with: .long(123)))
        let input = editing.objectModel.objectNBT
        child.input.prefersLook = false
        child.camera.keys = [ViewportKey.w]
        var focused = 0
        child.focusScene = { focused += 1 }
        root.exit.request()
        root.exit.continueEditing()
        await editing.previewWork.wait()
        await Task.yield()
        XCTAssertEqual(focused, 0)
        XCTAssertNotNil(child.editing?.isolation)
        XCTAssertEqual(child.dataEditor?.id, context.id)
        XCTAssertFalse(child.input.prefersLook)
        XCTAssertTrue(child.camera.keys.isEmpty)
        XCTAssertEqual(editing.objectModel.objectNBT, input)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertEqual(original.statusModel.history.worldActions, 0)
        child.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.editing === original)
        XCTAssertTrue(original.document === sourceDocument)
        let entry = try XCTUnwrap(root.application.pendingChanges.first)
        entry.review(in: root)
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertNotNil(child.editing?.isolation)
        XCTAssertEqual(child.sheet, .drafts)
        XCTAssertEqual(editing.objectModel.objectNBT, input)
        XCTAssertEqual(editing.statusModel.history.worldActions, 0)
        XCTAssertEqual(original.statusModel.history.worldActions, 0)
        XCTAssertEqual(try Data(contentsOf: fixture.file), sourceBytes)
        await root.shutdown()
    }

    func testCapturedStructureFirstSaveCancelKeepsBothOwnersUntilSaveOrExplicitDiscard() async throws {
        for save in [false, true] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            await fixture.open()
            let root = fixture.session
            let original = try XCTUnwrap(root.editing)
            let sourceBytes = try Data(contentsOf: fixture.file)
            let point = BlockPosition(x: 5, y: 1, z: 5)
            original.choose(point, extending: false)
            await original.waitForSelection()
            root.isolateSelection()
            await root.workshop.waitUntilReady()
            let child = try XCTUnwrap(root.workshop.activeEditor)
            let copy = try XCTUnwrap(child.editing)
            let captureFile = try XCTUnwrap(copy.structure).file
            let destination = fixture.root.appendingPathComponent("Isolated.nbt")
            XCTAssertFalse(copy.document === original.document)
            copy.perform { document, id in try await document.fill(BlockSelection(.zero, .zero), with: ExitScenario.gold, id: id) }
            await copy.waitForAction()
            var terminations = 0
            root.exit.terminate = { terminations += 1 }
            root.exit.request()
            root.exit.saveFiles()
            await root.exit.waitForSaving()
            XCTAssertEqual(terminations, 0)
            XCTAssertFalse(root.closing)
            XCTAssertFalse(child.closing)
            XCTAssertEqual(child.sheet, .exit)
            XCTAssertTrue(root.exit.error.isEmpty)
            XCTAssertTrue(copy.isNewStructure)
            XCTAssertTrue(copy.hasUnsavedChanges)
            XCTAssertEqual(copy.statusModel.history.entries.count, 1)
            XCTAssertTrue(root.editing === original)
            XCTAssertTrue(root.workshop.activeEditor === child)
            root.exit.continueEditing()
            if save {
                try await copy.saveAccepted(refreshView: false, destination: destination)
                root.exit.quit(save: true)
                await root.exit.waitForSaving()
                XCTAssertEqual(try StructureFormat.read(destination).state(.zero), ExitScenario.gold)
                XCTAssertFalse(copy.isNewStructure)
                XCTAssertFalse(copy.hasUnsavedChanges)
            } else {
                root.exit.quit(save: false)
                XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
            }
            XCTAssertEqual(terminations, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: captureFile.path))
            XCTAssertEqual(try Data(contentsOf: fixture.file), sourceBytes)
            XCTAssertEqual(original.statusModel.history.worldActions, 0)
            await root.shutdown()
        }
    }

    func testPendingCopyAndProfileStayDiscoverableFromACleanWorldAndReviewKeepsTheirOwners() async throws {
        let scenario = try ExitScenario(nested: false)
        defer { scenario.remove() }
        try await scenario.open()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let copy = try XCTUnwrap(child.editing)
        let region = scenario.player.world.appendingPathComponent("region/r.0.0.mca")
        let worldBytes = try Data(contentsOf: region)
        let structureBytes = try Data(contentsOf: scenario.structure)
        _ = try await copy.document.fill(BlockSelection(.zero, .zero), with: ExitScenario.gold, id: UUID())
        await copy.refreshStatus()
        root.players.text = try SNBT.encode(scenario.player.updated)
        let playerInput = root.players.text
        child.showWorld()
        XCTAssertFalse(try XCTUnwrap(root.editing).hasUnsavedChanges)
        let pending = root.application.pendingChanges
        XCTAssertEqual(pending.count, 2)
        let copyEntry = try XCTUnwrap(pending.first { if case .document = $0 { true } else { false } })
        let profileEntry = try XCTUnwrap(pending.first { if case .player = $0 { true } else { false } })
        copyEntry.review(in: root)
        XCTAssertTrue(root.workshop.activeEditor === child)
        let review = try XCTUnwrap(profileEntry.review(in: child))
        await review.value
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertEqual(root.dataEditor?.target, .player)
        XCTAssertEqual(root.dataEditor?.playerID, scenario.player.player.id)
        XCTAssertEqual(root.players.text, playerInput)
        XCTAssertTrue(copy.statusModel.isDirty)
        XCTAssertEqual(copy.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: region), worldBytes)
        XCTAssertEqual(try Data(contentsOf: scenario.structure), structureBytes)
        XCTAssertEqual(try Data(contentsOf: scenario.player.file), scenario.player.original)
        root.showScene()
        let abandoned = try XCTUnwrap(profileEntry.review(in: root))
        root.openSearch()
        await abandoned.value
        XCTAssertEqual(root.toolWorkspace, .search)
        XCTAssertNil(root.dataEditor)
        XCTAssertEqual(root.players.text, playerInput)
        await root.shutdown()
    }

    func testWindowCloseOffersSavingAndCancelKeepsEveryUnsavedOwner() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        root.players.text = try SNBT.encode(scenario.player.updated)
        try await root.players.acceptInventoryInput(for: scenario.player.player.id)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        let delegate = ApplicationDelegate(session: root)
        XCTAssertFalse(delegate.windowShouldClose(NSWindow()))
        XCTAssertEqual(terminations, 0)
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertNil(root.sheet)
        XCTAssertFalse(delegate.windowShouldClose(NSWindow()))
        XCTAssertFalse(root.closing)
        XCTAssertFalse(child.closing)
        XCTAssertEqual((root.workshop.activeEditor ?? root).sheet, .exit)
        XCTAssertTrue(root.exit.hasUnsavedChanges)
        root.exit.continueEditing()
        XCTAssertNil(root.sheet)
        XCTAssertNil(child.sheet)
        XCTAssertTrue(root.editing?.hasUnsavedChanges == true)
        XCTAssertTrue(child.editing?.hasUnsavedChanges == true)
        XCTAssertTrue(root.players.hasUnsavedChanges)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1))?.name, "minecraft:stone")
        XCTAssertNotEqual(try StructureFormat.read(scenario.structure).state(.zero), ExitScenario.gold)
        await root.shutdown()
    }

    func testSaveAndQuitKeepsDocumentsWhileAWorkshopReplacementIsPending() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(child.editing)
        try await editing.saveAccepted(refreshView: false)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Workshop file action held")
        let files = editing.files
        editing.fileAction("Preparing replacement…") {
            _ = try await files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let replacement = scenario.player.world.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(StructureFormat.read(scenario.structure), to: replacement)
        let replacingBegan = expectation(description: "Workshop replacement began")
        withObservationTracking {
            _ = root.workshop.busy
        } onChange: {
            replacingBegan.fulfill()
        }
        let replacing = Task { try await root.workshop.openForEditing(replacement) }
        await fulfillment(of: [replacingBegan], timeout: 1)
        XCTAssertTrue(root.workshop.busy)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.request()
        child.exit.quit(save: true)
        XCTAssertFalse(root.exit.busy)
        XCTAssertFalse(root.closing)
        XCTAssertFalse(child.closing)
        XCTAssertTrue(root.exit.error.contains("workspace to finish"))
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1))?.name, "minecraft:stone")
        gate.signal()
        try await replacing.value
        await root.workshop.waitUntilReady()
        XCTAssertFalse(root.workshop.busy)
        XCTAssertFalse(root.workshop.editor === child)
        XCTAssertTrue(child.closing)
        XCTAssertEqual(try StructureFormat.read(replacement).state(.zero), ExitScenario.gold)
        root.exit.continueEditing()
        root.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        try scenario.verifySavedDocuments()
        await root.shutdown()
    }

    func testWorkshopExitSavesTheWorldStructureAndLocalPlayer() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        let child = try XCTUnwrap(scenario.session.workshop.editor)
        XCTAssertTrue(child.exit === scenario.session.exit)
        try await scenario.editDocuments()
        scenario.session.players.text = try SNBT.encode(scenario.player.updated)
        var terminations = 0
        scenario.session.exit.terminate = { terminations += 1 }
        child.exit.request()
        XCTAssertEqual(child.sheet, .exit)
        child.exit.quit(save: true)
        XCTAssertTrue(child.exit.busy)
        XCTAssertFalse(EditorCommand.save.enabled(in: child))
        XCTAssertFalse(EditorCommand.undo.enabled(in: scenario.session))
        await child.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertTrue(scenario.session.closing)
        XCTAssertTrue(child.closing)
        XCTAssertFalse(child.exit.busy)
        try scenario.verifySavedDocuments()
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player, scenario.player.updated)
        await scenario.session.shutdown()
    }

    func testFailedWorkshopSaveKeepsBothDocumentsAndAllowsRetry() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(child.editing)
        let lease = try SaveLease(document: scenario.structure, isWorld: false)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.request()
        child.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(root.closing)
        XCTAssertFalse(child.closing)
        XCTAssertFalse(root.exit.busy)
        XCTAssertFalse(child.exit.error.isEmpty)
        let unsaved = await editing.needsSaving()
        XCTAssertTrue(unsaved)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        lease.release()
        child.exit.continueEditing()
        XCTAssertNil(root.sheet)
        XCTAssertNil(child.sheet)
        XCTAssertTrue(root.exit.error.isEmpty)
        child.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        try scenario.verifySavedDocuments()
        await root.shutdown()
    }

    func testSaveAllAfterClearHistoryKeepsWorldStructureAndRichPlayerDataInBothLayouts() async throws {
        for nested in [false, true] {
            let scenario = try ExitScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            try await scenario.open()
            try await scenario.editDocuments()
            let root = scenario.session
            let child = try XCTUnwrap(root.workshop.editor)
            root.players.text = try SNBT.encode(scenario.player.updated)
            for editing in [try XCTUnwrap(root.editing), try XCTUnwrap(child.editing)] {
                editing.clearHistory(editing.statusModel.history)
                await editing.waitForAction()
                XCTAssertEqual(editing.statusModel.history.worldActions, 0)
                XCTAssertTrue(editing.hasUnsavedChanges)
            }
            XCTAssertTrue(root.exit.hasUnsavedChanges)
            XCTAssertTrue(root.players.hasUnacceptedInput)
            var terminations = 0
            root.exit.terminate = { terminations += 1 }
            child.exit.quit(save: true)
            await root.exit.waitForSaving()
            XCTAssertEqual(terminations, 1)
            XCTAssertTrue(root.closing)
            XCTAssertTrue(child.closing)
            try scenario.verifySavedDocuments()
            try scenario.player.verify()
            XCTAssertFalse(root.players.hasUnsavedChanges)
            XCTAssertTrue(root.players.savedFiles.isEmpty)
            XCTAssertEqual(child.editing?.statusModel.savedFiles, [SavedFileChange(file: scenario.structure)])
            XCTAssertEqual(root.editing?.statusModel.savedFiles, [SavedFileChange(file: scenario.player.world.appendingPathComponent("region/r.0.0.mca"))])
            await root.shutdown()
        }
    }

    func testProfileSaveFailureKeepsBothDocumentsAndAllowsSaveAllRetryInBothLayouts() async throws {
        for nested in [false, true] {
            let scenario = try ExitScenario(nested: nested, rich: true)
            defer { scenario.remove() }
            try await scenario.open()
            try await scenario.editDocuments()
            let root = scenario.session
            let child = try XCTUnwrap(root.workshop.editor)
            let world = try XCTUnwrap(root.editing)
            let structure = try XCTUnwrap(child.editing)
            root.players.text = try SNBT.encode(scenario.player.updated)
            let draft = root.players.text
            let structureBytes = try Data(contentsOf: scenario.structure)
            let region = scenario.player.world.appendingPathComponent("region/r.0.0.mca")
            let worldBytes = try Data(contentsOf: region)
            let lease = try SaveLease(document: scenario.player.world, isWorld: true)
            var terminations = 0
            root.exit.terminate = { terminations += 1 }
            child.exit.quit(save: true)
            await root.exit.waitForSaving()
            XCTAssertEqual(terminations, 0)
            XCTAssertFalse(root.closing)
            XCTAssertFalse(child.closing)
            XCTAssertFalse(root.exit.busy)
            XCTAssertFalse(root.exit.error.isEmpty)
            XCTAssertEqual(root.exit.error, root.players.status)
            XCTAssertTrue(root.players.hasUnsavedChanges)
            XCTAssertEqual(root.players.text, draft)
            XCTAssertTrue(world.hasUnsavedChanges)
            XCTAssertTrue(structure.hasUnsavedChanges)
            XCTAssertEqual(world.statusModel.history.worldActions, 1)
            XCTAssertEqual(structure.statusModel.history.worldActions, 1)
            XCTAssertEqual(try Data(contentsOf: scenario.player.file), scenario.player.original)
            XCTAssertEqual(try Data(contentsOf: region), worldBytes)
            XCTAssertEqual(try Data(contentsOf: scenario.structure), structureBytes)
            XCTAssertTrue(root.players.savedFiles.isEmpty)
            XCTAssertTrue(world.statusModel.savedFiles.isEmpty)
            XCTAssertTrue(structure.statusModel.savedFiles.isEmpty)
            lease.release()
            child.exit.continueEditing()
            child.exit.quit(save: true)
            await root.exit.waitForSaving()
            XCTAssertEqual(terminations, 1)
            try scenario.verifySavedDocuments()
            try scenario.player.verify()
            await root.shutdown()
        }
    }

    func testPlayerInputAfterItsSaveKeepsTheApplicationOpenUntilRetry() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let editing = try XCTUnwrap(root.editing)
        root.players.text = try SNBT.encode(scenario.player.updated)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = try await hold(editing.document, with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        root.exit.quit(save: true)
        try await waitForSave(editing)
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player, scenario.player.updated)
        let newer = try NBTPath(components: [.key("CustomPlayer")]).replacing(in: scenario.player.updated, with: .long(43))
        root.players.text = try SNBT.encode(newer)
        gate.signal()
        _ = try await holding.value
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(root.closing)
        XCTAssertTrue(root.players.hasUnacceptedInput)
        XCTAssertEqual(try SNBT.decode(root.players.text), newer)
        XCTAssertTrue(root.exit.error.contains("New changes"))
        root.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(try PlayerStorage.list(scenario.player.world).first?.player, newer)
        await root.shutdown()
    }

    func testWorldEditWhileTheWorkshopSavesRemainsUnsavedAndCanBeRetried() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let world = try XCTUnwrap(root.editing)
        let structure = try XCTUnwrap(child.editing)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = try await hold(structure.document, with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.quit(save: true)
        try await waitForSave(structure)
        let point = BlockPosition(x: 2, y: 1, z: 1)
        _ = try await world.document.fill(BlockSelection(point, point), with: ExitScenario.gold, id: UUID())
        await world.refreshStatus()
        root.open(scenario.structure, preparedMaterials: scenario.materials)
        await root.workshop.close()
        XCTAssertTrue(root.editing === world)
        XCTAssertTrue(root.workshop.editor === child)
        XCTAssertNil(root.openingStage)
        gate.signal()
        _ = try await holding.value
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(root.closing)
        let unsaved = await world.needsSaving()
        XCTAssertTrue(unsaved)
        XCTAssertTrue(root.exit.error.contains("New changes"))
        XCTAssertEqual(try scenario.readWorld(point)?.name, "minecraft:stone")
        child.exit.quit(save: true)
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(try scenario.readWorld(point), ExitScenario.gold)
        await root.shutdown()
    }

    func testWorkshopQuitFinishesTheAcceptedSaveAndSkipsFurtherSaves() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let editing = try XCTUnwrap(root.editing)
        let original = try Data(contentsOf: scenario.structure)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = try await hold(editing.document, with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        child.exit.quit(save: true)
        try await waitForSave(editing)
        child.exit.quit(save: false)
        root.exit.quit(save: false)
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(root.closing)
        XCTAssertFalse(child.closing)
        XCTAssertTrue(root.exit.busy)
        root.open(scenario.structure, preparedMaterials: scenario.materials)
        gate.signal()
        _ = try await holding.value
        await root.exit.waitForSaving()
        XCTAssertEqual(terminations, 1)
        XCTAssertTrue(root.closing)
        XCTAssertTrue(child.closing)
        XCTAssertEqual(try Data(contentsOf: scenario.structure), original)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1)), .air)
        await root.shutdown()
    }

    func testWindowCloseFinishesCommandSaveAndItsJournalBeforeTermination() async throws {
        let scenario = try ExitScenario(log: true)
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let editing = try XCTUnwrap(root.editing)
        let journal = try XCTUnwrap(root.issues.journal)
        let original = try Data(contentsOf: scenario.structure)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = try await hold(editing.document, with: gate)
        var terminations = 0
        var records: [[String: Any]] = []
        root.exit.terminate = {
            terminations += 1
            records =
                (try? String(contentsOf: journal.file, encoding: .utf8))?.split(separator: "\n").compactMap {
                    try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
                } ?? []
        }
        editing.save()
        XCTAssertNil(editing.statusModel.saveProgress)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1))?.name, "minecraft:stone")
        let delegate = ApplicationDelegate(session: root)
        XCTAssertFalse(delegate.windowShouldClose(NSWindow()))
        XCTAssertEqual(terminations, 0)
        XCTAssertFalse(root.closing)
        XCTAssertNil(root.workshop.activeEditor)
        XCTAssertNil(root.sheet)
        XCTAssertFalse(delegate.windowShouldClose(NSWindow()))
        XCTAssertEqual((root.workshop.activeEditor ?? root).sheet, .exit)
        root.exit.quit(save: false)
        XCTAssertTrue(root.exit.busy)
        try await waitForSave(editing)
        gate.signal()
        _ = try await holding.value
        await root.exit.waitForSaving()
        await editing.settleCurrentAction()
        XCTAssertEqual(terminations, 1)
        XCTAssertTrue(root.closing)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1)), .air)
        XCTAssertEqual(try Data(contentsOf: scenario.structure), original)
        XCTAssertTrue(records.contains { $0["name"] as? String == "Save" && $0["outcome"] as? String == LoadingProgress.Outcome.completed.rawValue })
        await root.shutdown()
    }

    func testQuitWaitsForADirectAcceptedSave() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        try await scenario.editDocuments()
        let root = scenario.session
        let editing = try XCTUnwrap(root.editing)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let holding = try await hold(editing.document, with: gate)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        let saving = Task { try await editing.saveAccepted(refreshView: false) }
        try await waitForSave(editing)
        root.exit.quit(save: false)
        XCTAssertEqual(terminations, 0)
        XCTAssertTrue(root.exit.busy)
        gate.signal()
        _ = try await holding.value
        await root.exit.waitForSaving()
        try await saving.value
        XCTAssertEqual(terminations, 1)
        XCTAssertEqual(try scenario.readWorld(.init(x: 1, y: 1, z: 1)), .air)
        await root.shutdown()
    }

    func testQuitFinishesAnAcceptedPlayerSaveAfterChangingWorlds() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        let next = try PlayerSaveScenario(nested: false)
        defer {
            scenario.remove()
            next.remove()
        }
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let started = expectation(description: "Player writer held")
        let worker = WorkPool(name: "Exit player save fixture", count: 1)
        let players = PlayerSession(write: { player, text in
            try await worker.run {
                started.fulfill()
                gate.wait()
                return try PlayerStorage.save(player, SNBT.decode(text))
            }
        })
        let root = DocumentSession(options: try LaunchOptions(["--no-cache"]), players: players)
        players.world = scenario.world
        await players.reload()
        players.text = try SNBT.encode(scenario.updated)
        var terminations = 0
        root.exit.terminate = { terminations += 1 }
        let saving = Task { await players.save() }
        await fulfillment(of: [started], timeout: 5)
        players.world = next.world
        await players.reload()
        root.exit.quit(save: false)
        XCTAssertEqual(terminations, 0)
        XCTAssertTrue(root.exit.busy)
        XCTAssertFalse(root.closing)
        let additional = await players.save()
        XCTAssertFalse(additional)
        gate.signal()
        await root.exit.waitForSaving()
        let saved = await saving.value
        XCTAssertFalse(saved)
        XCTAssertEqual(terminations, 1)
        try scenario.verify()
        XCTAssertEqual(try Data(contentsOf: next.file), next.original)
        await root.shutdown()
    }

    func testClosingOnlyTheWorkshopLeavesApplicationExitAvailable() async throws {
        let scenario = try ExitScenario()
        defer { scenario.remove() }
        try await scenario.open()
        let root = scenario.session
        let child = try XCTUnwrap(root.workshop.editor)
        let exit = root.exit
        await root.workshop.close()
        XCTAssertNil(root.workshop.editor)
        XCTAssertTrue(child.closing)
        XCTAssertFalse(root.closing)
        XCTAssertFalse(exit.closed)
        root.exit.request()
        XCTAssertEqual(root.sheet, .exit)
        root.exit.continueEditing()
        XCTAssertNil(root.sheet)
        root.open(scenario.player.world, preparedMaterials: scenario.materials)
        await root.waitForOpening()
        XCTAssertNotNil(root.editing, root.details)
        XCTAssertTrue(root.exit === exit)
        await root.shutdown()
    }

    private func hold(_ document: WorldDocument, with gate: DispatchSemaphore) async throws -> Task<Bool, Error> {
        let started = expectation(description: "Document writer held")
        let files = await document.files
        let holding = Task {
            try await files.run {
                started.fulfill()
                gate.wait()
                return true
            }
        }
        await fulfillment(of: [started], timeout: 5)
        return holding
    }

    private func waitForSave(_ editing: EditingSession) async throws {
        if editing.statusModel.saveProgress == nil || editing.statusModel.saveProgress?.snapshot.outcome != nil {
            let began = expectation(description: "Save progress published")
            withObservationTracking {
                _ = editing.statusModel.saveProgress
            } onChange: {
                began.fulfill()
            }
            await fulfillment(of: [began], timeout: 10)
        }
        let progress = try XCTUnwrap(editing.statusModel.saveProgress, "Save did not publish progress")
        XCTAssertNil(progress.snapshot.outcome, "The held writer must still have a pending Save")
    }
}

@MainActor private final class ExitInputScenario {
    let fixture: EditorFeedbackFixture
    let looking: Bool
    private let restored = XCTestExpectation(description: "Scene focus restored")
    private var camera: CameraPresentation!

    init(looking: Bool) throws {
        fixture = try EditorFeedbackFixture()
        self.looking = looking
    }

    func verify(in test: XCTestCase) async {
        let session = fixture.session
        let restored = restored
        session.focusScene = { restored.fulfill() }
        session.input.prefersLook = looking
        session.input.active = true
        session.input.rightButtonHeld = true
        session.camera.keys = [ViewportKey.w]
        session.camera.inputAt = 20
        camera = session.cameraPresentation
        session.exit.request()
        session.exit.continueEditing()
        await test.fulfillment(of: [restored], timeout: 3)
        XCTAssertEqual(session.input.prefersLook, looking)
        XCTAssertFalse(session.input.rightButtonHeld)
        XCTAssertTrue(session.camera.keys.isEmpty)
        XCTAssertNil(session.camera.inputAt)
        session.tick(at: 21, delta: 1, fast: true)
        XCTAssertEqual(session.cameraPresentation, camera)
        session.focusScene = nil
    }
}

@MainActor private final class ExitScenario {
    static let gold = BlockState(name: "minecraft:gold_block", properties: [:])
    let player: PlayerSaveScenario
    let session: DocumentSession
    let structure: URL
    let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])

    init(log: Bool = false, nested: Bool = true, rich: Bool = false) throws {
        player = try PlayerSaveScenario(nested: nested, rich: rich)
        structure = player.world.appendingPathComponent("workshop.nbt")
        let logs = player.world.appendingPathComponent("drafts")
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", logs.path]), issues: log ? IssueLog(directory: logs) : nil)
    }

    func open() async throws {
        session.open(player.world, preparedMaterials: materials)
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.reload()
        await session.players.choose(player.player.id)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 2, 2), palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
            indices: [1, 0, 0, 0, 0, 0, 0, 0], objects: [])
        try StructureFormat.write(value, to: structure)
        try await session.workshop.openForEditing(structure)
        await session.workshop.waitUntilReady()
        _ = try XCTUnwrap(session.workshop.editor?.editing, session.workshop.editor?.details ?? "No workshop")
    }

    func editDocuments() async throws {
        let world = try XCTUnwrap(session.editing)
        let child = try XCTUnwrap(session.workshop.editor?.editing)
        let point = BlockPosition(x: 1, y: 1, z: 1)
        _ = try await world.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        _ = try await child.document.fill(BlockSelection(.zero, .zero), with: Self.gold, id: UUID())
        await world.refreshStatus()
        await child.refreshStatus()
    }

    func readWorld(_ point: BlockPosition) throws -> BlockState? {
        try AnvilReader(world: player.world).read(point.column)?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15)
    }

    func verifySavedDocuments() throws {
        XCTAssertEqual(try readWorld(.init(x: 1, y: 1, z: 1)), .air)
        XCTAssertEqual(try StructureFormat.read(structure).state(.zero), Self.gold)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: player.world, includingPropertiesForKeys: nil))
        XCTAssertFalse(files.allObjects.compactMap { $0 as? URL }.contains { $0.lastPathComponent.hasPrefix(".structura-write-") })
    }

    func remove() { player.remove() }
}
