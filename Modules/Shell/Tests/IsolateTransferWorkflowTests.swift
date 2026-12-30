import AppKit
import Document
import Editing
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateTransferWorkflowTests: XCTestCase {
    private enum Replacement { case save, discard, cancel, cancelSave, navigation, unrelatedData, selectedData }
    private let area = BlockSelection(.zero, .init(x: 11, y: 3, z: 9))
    private let gold = BlockState(name: "minecraft:gold_block", properties: [:])

    func testEmptyAndUntouchedIsolatesReplaceWithoutPromptAndExplicitSaveWritesTheTurtle() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        var turtle = try SaveWorldFixture.fields(fixture.parent)
        turtle["id"] = .string("minecraft:turtle")
        turtle["Passengers"] = nil
        var entities = try SaveWorldFixture.fields(fixture.root(folder: "entities"))
        entities["Entities"] = .list(type: 10, [.compound(turtle)])
        let entitiesFolder = fixture.world.appendingPathComponent("entities")
        try AnvilWriter.write([SaveWorldFixture.first: try NBTWriter.encode(.compound(entities))], to: entitiesFolder)
        let entityFile = entitiesFolder.appendingPathComponent("r.0.0.mca")
        let terrainFile = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let entityBytes = try Data(contentsOf: entityFile)
        let terrainBytes = try Data(contentsOf: terrainFile)

        let probe = DialogProbe()
        probe.response = .alertThirdButtonReturn
        let root = try await open(fixture.world, dialogs: probe.dialogs())
        let source = try XCTUnwrap(root.editing)
        let column = try await source.document.column(SaveWorldFixture.first)
        let entity = try XCTUnwrap(column?.entities.first)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        var previous = try XCTUnwrap(root.workshop.activeEditor)
        for _ in 0..<2 {
            let prior = try XCTUnwrap(previous.editing)
            let temporaryPath = try XCTUnwrap(prior.structure?.file)
            XCTAssertTrue(prior.isNewStructure)
            XCTAssertFalse(prior.hasUnsavedChanges)
            let needsSaving = await prior.needsSaving()
            XCTAssertFalse(needsSaving)
            XCTAssertTrue(root.application.pendingChanges.isEmpty)
            previous.showWorld()
            source.select(entity)
            await source.waitForSelection()
            root.isolateSelection()
            await root.workshop.waitUntilReady()
            let next = try XCTUnwrap(root.workshop.activeEditor, probe.messages.description)
            XCTAssertFalse(next === previous)
            XCTAssertTrue(previous.closing)
            XCTAssertFalse(FileManager.default.fileExists(atPath: temporaryPath.path))
            XCTAssertEqual(next.editing?.selectedEntity?.id, "minecraft:turtle")
            previous = next
        }
        XCTAssertTrue(probe.messages.isEmpty, probe.messages.description)

        let isolated = try XCTUnwrap(previous.editing)
        let destination = fixture.world.appendingPathComponent("Isolated turtle.nbt")
        XCTAssertFalse(isolated.hasUnsavedChanges)
        XCTAssertEqual(EditorCommand.save.title(in: previous), "Save structure")
        XCTAssertTrue(EditorCommand.save.enabled(in: previous))
        try await isolated.saveAccepted(refreshView: false, destination: destination)
        let saved = try StructureFormat.read(destination)
        XCTAssertEqual(saved.entities?.count, 1)
        XCTAssertEqual(saved.entities?.first?["id"], .string("minecraft:turtle"))
        XCTAssertEqual(saved.entities?.first?["test:entity"], SaveWorldFixture.typed)
        XCTAssertEqual(isolated.structure?.file, destination)
        XCTAssertFalse(isolated.isNewStructure)
        XCTAssertTrue(root.editing === source)
        XCTAssertEqual(try Data(contentsOf: entityFile), entityBytes)
        XCTAssertEqual(try Data(contentsOf: terrainFile), terrainBytes)
        await root.shutdown()
    }

    func testDirtyWorldCopiesItsFullLargeSelectionWithoutASavePrompt() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let probe = DialogProbe()
        let root = try await open(fixture.world, dialogs: probe.dialogs())
        let source = try XCTUnwrap(root.editing)
        await dirty(source)
        source.select(area)
        let captured = try await source.document.readSelection(SelectionRequest(selection: area)).value
        let history = await source.document.history()
        let before = await source.document.snapshot()
        let bytes = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let child = try XCTUnwrap(root.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertEqual(copy.documentBounds?.dimensions, SIMD3(12, 8, 10))
        let actual = try await copy.document.readSelection(area)
        assertContents(actual, captured)
        XCTAssertTrue(probe.messages.isEmpty)
        XCTAssertTrue(source.statusModel.isDirty)
        XCTAssertEqual(source.selection, area)
        let after = await source.document.snapshot()
        let afterHistory = await source.document.history()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        XCTAssertEqual(afterHistory, history)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), bytes)
        await root.shutdown()
    }

    func testDontSaveReplacesOnlyTheNamedRoomAndKeepsTheDirtyWorld() async throws { try await replacement(.discard) }
    func testSaveFinishesRoomReplacementAndWritesOnlyThePreviousIsolate() async throws { try await replacement(.save) }
    func testCancelKeepsThePreviousRoomAndSource() async throws { try await replacement(.cancel) }
    func testCancelSavePathKeepsThePreviousRoomAndSource() async throws { try await replacement(.cancelSave) }
    func testNavigationDuringConfirmationDoesNotInvalidateTheCapturedData() async throws { try await replacement(.navigation) }
    func testUnrelatedSourceColumnChangesDoNotInvalidateTheCapturedData() async throws { try await replacement(.unrelatedData) }
    func testSelectedDataChangesRefuseReplacementWithoutDiscardingThePreviousRoom() async throws { try await replacement(.selectedData) }

    func testReopenOfTheSameIsolateReadsAfterSaveAndKeepsThePreviousRoomOnCancel() async throws {
        for linked in [false, true] {
            let fixture = try SaveWorldFixture()
            defer { fixture.remove() }
            let path = fixture.world.appendingPathComponent("Room.nbt")
            let stone = BlockState(name: "minecraft:stone", properties: [:])
            let glass = BlockState(name: "minecraft:glass", properties: [:])
            try StructureFormat.write(
                BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [stone], indices: [0], objects: []), to: path)
            let choice = linked ? fixture.world.appendingPathComponent("Link.nbt") : path
            if linked { try FileManager.default.createSymbolicLink(at: choice, withDestinationURL: path) }
            let probe = DialogProbe()
            let root = try await open(fixture.world, dialogs: probe.dialogs())
            let source = try XCTUnwrap(root.editing)
            try await root.workshop.openForEditing(path)
            let previous = try XCTUnwrap(root.workshop.activeEditor)
            let room = try XCTUnwrap(previous.editing)
            room.perform { document, id in try await document.fill(.init(.zero, .zero), with: glass, id: id) }
            await room.waitForAction()
            let history = await room.document.history()

            probe.response = .alertThirdButtonReturn
            try await root.workshop.openForEditing(choice)
            XCTAssertTrue(root.workshop.activeEditor === previous)
            XCTAssertTrue(room.hasUnsavedChanges)
            let historyAfterCancel = await room.document.history()
            XCTAssertEqual(historyAfterCancel, history)
            XCTAssertEqual(try StructureFormat.read(path).state(.zero), stone)

            probe.response = .alertFirstButtonReturn
            try await root.workshop.openForEditing(choice)
            let reopened = try XCTUnwrap(root.workshop.activeEditor)
            let current = try XCTUnwrap(reopened.editing)
            XCTAssertFalse(reopened === previous)
            let saved = try await current.document.readSelection(BlockSelection(.zero, .zero))
            XCTAssertEqual(saved.state(.zero), glass)
            XCTAssertEqual(try StructureFormat.read(path).state(.zero), glass)
            let gold = self.gold
            current.perform { document, id in try await document.fill(.init(.zero, .zero), with: gold, id: id) }
            await current.waitForAction()
            try await current.saveAccepted(refreshView: false)
            XCTAssertEqual(try StructureFormat.read(path).state(.zero), gold)

            current.perform { document, id in try await document.fill(.init(.zero, .zero), with: stone, id: id) }
            await current.waitForAction()
            probe.response = .alertSecondButtonReturn
            try await root.workshop.openForEditing(path)
            let diskRoom = try XCTUnwrap(root.workshop.activeEditor?.editing)
            XCTAssertFalse(diskRoom === current)
            let diskContents = try await diskRoom.document.readSelection(BlockSelection(.zero, .zero))
            XCTAssertEqual(diskContents.state(.zero), gold)
            XCTAssertEqual(try StructureFormat.read(path).state(.zero), gold)
            XCTAssertTrue(root.editing === source)
            XCTAssertFalse(source.hasUnsavedChanges)
            XCTAssertEqual(probe.messages.count, 3)
            if linked { XCTAssertEqual(try choice.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink, true) }
            await root.shutdown()
        }
    }

    private func replacement(_ action: Replacement) async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let output = fixture.world.appendingPathComponent("previous-isolate.nbt")
        let probe = DialogProbe()
        let root = try await open(fixture.world, dialogs: probe.dialogs())
        let source = try XCTUnwrap(root.editing)
        await dirty(source)
        source.select(area)
        let captured = try await source.document.readSelection(SelectionRequest(selection: area)).value
        let sourceBytes = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let previous = try XCTUnwrap(root.workshop.activeEditor)
        let room = try XCTUnwrap(previous.editing)
        if action == .save { try await room.saveAccepted(destination: output) }
        let previousMaterial = gold
        room.perform { document, id in try await document.fill(.init(.zero, .zero), with: previousMaterial, id: id) }
        await room.waitForAction()
        let roomBefore = await room.document.snapshot()
        let historyBefore = await room.document.history()
        let title = previous.title
        previous.showWorld()
        probe.response =
            action == .save || action == .cancelSave
            ? .alertFirstButtonReturn
            : action == .cancel ? .alertThirdButtonReturn : .alertSecondButtonReturn
        probe.cancelSave = action == .cancelSave
        probe.beforeResponse = { [weak root, weak source] in
            guard let root, let source else { return }
            if action == .navigation {
                root.showWorkspace(.tools(.wiki), preservingPreview: true)
            } else if action == .unrelatedData || action == .selectedData {
                let point = BlockPosition(x: action == .unrelatedData ? 17 : 2, y: 1, z: 1)
                source.perform { document, id in
                    try await document.fill(.init(point, point), with: .init(name: "minecraft:diamond_block", properties: [:]), id: id)
                }
                await source.waitForAction()
            }
        }
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        probe.beforeResponse = nil
        XCTAssertEqual(probe.messages.count, 1, probe.messages.description)
        XCTAssertTrue(probe.messages.first?.contains("Save changes to " + title + " before replacing it?") == true, probe.messages.description)
        XCTAssertTrue(probe.messages.first?.contains("Your source document stays open") == true)
        let accepted = action != .cancel && action != .cancelSave && action != .selectedData
        if accepted {
            let child = try XCTUnwrap(root.workshop.activeEditor, probe.messages.description)
            XCTAssertFalse(child === previous)
            let actual = try await XCTUnwrap(child.editing).document.readSelection(area)
            assertContents(actual, captured)
            XCTAssertEqual(child.editing?.documentBounds?.dimensions, SIMD3(12, 8, 10))
        } else {
            XCTAssertTrue(root.applicationRoot.isolatedDocument === previous)
            let roomAfter = await room.document.snapshot()
            let historyAfter = await room.document.history()
            XCTAssertEqual(roomAfter.stateDigest, roomBefore.stateDigest)
            XCTAssertEqual(historyAfter, historyBefore)
            XCTAssertTrue(room.isNewStructure)
            XCTAssertTrue(room.statusModel.isDirty)
        }
        if action == .save {
            XCTAssertEqual(try StructureFormat.read(output).state(.zero), gold)
        } else {
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
        XCTAssertTrue(source.statusModel.isDirty)
        XCTAssertEqual(source.selection, area)
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), sourceBytes)
        if action == .selectedData {
            XCTAssertTrue(root.issues.issues.contains { $0.text.contains("source data changed") })
        }
        await root.shutdown()
    }

    func testNativeCopyAndPasteKeepAnIndependentTypedSnapshotAcrossSourceReplacement() async throws {
        let world = try SaveWorldFixture()
        defer { world.remove() }
        let next = try EditorFeedbackFixture()
        defer { next.remove() }
        let root = try await open(world.world)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        room.showWorld()
        let source = try XCTUnwrap(root.editing)
        let selected = BlockSelection(.zero, .init(x: 3, y: 3, z: 3))
        source.select(selected)
        let expected = try await source.document.readSelection(SelectionRequest(selection: selected)).value
        let copyMenu = NSMenu()
        let copyCommands = ApplicationMenu(session: root)
        copyCommands.edit(copyMenu, textEditor: nil)
        let copy = try XCTUnwrap(copyMenu.item(withTitle: "Copy selection"))
        XCTAssertEqual(copy.keyEquivalent, "c")
        copyMenu.performActionForItem(at: copyMenu.index(of: copy))
        await source.waitForAction()
        XCTAssertNotNil(root.application.clipboard)
        let materials = source.exportMaterials
        root.open(next.file, preparedMaterials: materials)
        await root.waitForOpening()
        XCTAssertTrue(source.retired)
        let hidden = world.world.appendingPathExtension("hidden")
        try FileManager.default.moveItem(at: world.world, to: hidden)
        defer { try? FileManager.default.moveItem(at: hidden, to: world.world) }
        root.workshop.resume(room)
        let editing = try XCTUnwrap(room.editing)
        let pasteMenu = NSMenu()
        let pasteCommands = ApplicationMenu(session: room)
        pasteCommands.edit(pasteMenu, textEditor: nil)
        let paste = try XCTUnwrap(pasteMenu.item(withTitle: "Paste"))
        XCTAssertTrue(paste.isEnabled)
        XCTAssertEqual(paste.keyEquivalent, "v")
        pasteMenu.performActionForItem(at: pasteMenu.index(of: paste))
        let clipboard = try XCTUnwrap(editing.paintClipboard)
        assertContents(clipboard, expected)
        XCTAssertEqual(clipboard.anchorScope, expected.anchorScope)
        editing.setPlacementCoordinate(.x, to: 1)
        editing.setPlacementCoordinate(.y, to: 1)
        editing.setPlacementCoordinate(.z, to: 1)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.apply()
        await editing.waitForAction()
        let placed = try await editing.document.readSelection(.init(.init(x: 1, y: 1, z: 1), .init(x: 4, y: 4, z: 4)))
        XCTAssertEqual(placed.objects.first?.data["test:container"], SaveWorldFixture.typed)
        XCTAssertEqual(placed.entities?.first?["test:entity"], SaveWorldFixture.typed)
        let snapshot = root.application.clipboard?.id
        let textMenu = NSMenu()
        pasteCommands.edit(textMenu, textEditor: NSTextView())
        XCTAssertEqual(textMenu.item(withTitle: "Copy")?.action, NSSelectorFromString("copy:"))
        XCTAssertEqual(textMenu.item(withTitle: "Paste")?.action, NSSelectorFromString("paste:"))
        XCTAssertEqual(root.application.clipboard?.id, snapshot)
        await root.shutdown()
    }

    func testAnOlderPendingCopyCannotReplaceTheNewerCopyFromAnotherDocument() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let source = try XCTUnwrap(root.editing)
        root.showIsolate()
        await root.workshop.waitUntilReady()
        let room = try XCTUnwrap(root.workshop.activeEditor)
        let target = try XCTUnwrap(room.editing)
        room.showWorld()
        source.select(.init(.init(x: 8, y: 0, z: 4), .init(x: 9, y: 0, z: 4)))
        await source.waitForSelection()
        source.trimCopyMargins = true
        let began = expectation(description: "Clipboard trimming worker held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holding = Task {
            try await source.files.run {
                began.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [began], timeout: 5)
        root.copySelection()
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while source.files.outstanding < 2, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertGreaterThanOrEqual(source.files.outstanding, 2)
        let newer = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [gold], indices: [0], objects: [])
        target.showVirtual(newer, name: "Newer copy")
        room.copySelection()
        let snapshot = try XCTUnwrap(root.application.clipboard)
        release.signal()
        _ = try await holding.value
        await source.waitForAction()
        XCTAssertEqual(root.application.clipboard?.id, snapshot.id)
        XCTAssertEqual(root.application.clipboard?.value.state(.zero), gold)
        XCTAssertEqual(source.clipboard?.state(.zero)?.name, "minecraft:stone")
        await root.shutdown()
    }

    private func open(_ world: URL, dialogs: WindowDialogs = WindowDialogs()) async throws -> DocumentSession {
        let level: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955), "LevelName": .string("Isolate transfer"), "DayTime": .long(6000),
                "SpawnX": .int(1), "SpawnY": .int(7), "SpawnZ": .int(1),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let root = DocumentSession(options: try LaunchOptions(["--no-cache", "--diagnostics", "off"]), dialogs: dialogs)
        let materials = try await Task.detached { try TestResources.materials() }.value
        root.open(world, preparedMaterials: materials)
        await root.waitForOpening()
        XCTAssertNotNil(root.editing, root.details)
        return root
    }

    private func dirty(_ editing: EditingSession) async {
        let point = BlockPosition(x: 1, y: 1, z: 1)
        editing.perform { document, id in
            try await document.fill(.init(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: id)
        }
        await editing.waitForAction()
    }

    private func assertContents(_ actual: BlockClipboard, _ expected: BlockClipboard, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.size, expected.size, file: file, line: line)
        XCTAssertEqual(actual.indices.map { actual.palette[Int($0)] }, expected.indices.map { expected.palette[Int($0)] }, file: file, line: line)
        XCTAssertEqual(actual.objects, expected.objects, file: file, line: line)
        XCTAssertEqual(actual.entities, expected.entities, file: file, line: line)
        XCTAssertEqual(actual.dataVersion, expected.dataVersion, file: file, line: line)
    }
}

@MainActor private final class DialogProbe {
    var response = NSApplication.ModalResponse.alertSecondButtonReturn
    var cancelSave = false
    var messages: [String] = []
    var beforeResponse: (@MainActor () async -> Void)?

    func dialogs() -> WindowDialogs {
        WindowDialogs(presenter: { [weak self] window, completion in
            guard let self else {
                completion(.cancel)
                return
            }
            if window is NSSavePanel {
                XCTAssertTrue(cancelSave, "Unexpected first-save file request")
                completion(.cancel)
            } else {
                messages.append(text(window.contentView))
                Task { @MainActor in
                    await self.beforeResponse?()
                    completion(self.response)
                }
            }
        })
    }

    private func text(_ view: NSView?) -> String {
        guard let view else { return "" }
        let own = (view as? NSTextField)?.stringValue ?? ""
        return ([own] + view.subviews.map { text($0) }).joined(separator: "\n")
    }
}
