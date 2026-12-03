import AppKit
import Assets
import Concurrency
import DataEditing
import Document
import Editing
import Formats
import Meshing
import Rendering
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class OpenReplacementTests: XCTestCase {
    @MainActor private final class Answer {
        var value = NSApplication.ModalResponse.alertSecondButtonReturn
        var count = 0
        var panels = 0
        var dialogs: WindowDialogs {
            WindowDialogs { [self] sheet, reply in
                if sheet is NSSavePanel {
                    panels += 1
                    reply(.cancel)
                } else {
                    count += 1
                    reply(value)
                }
            }
        }
    }

    private struct Snapshot {
        let digest: Data
        let history: DocumentHistory
        let nbt: String
        let draftRevision: UInt64
    }

    func testFailedShortcutAndRetryKeepAcceptedEditsAndNBTInput() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        let replacement = fixture.root.appendingPathComponent("broken.nbt")
        let broken = Data([1, 2, 3])
        try broken.write(to: replacement)
        session.chooseShortcut(replacement)
        try await wait { session.openingFailure != nil && session.openingStage == nil }
        await session.waitForOpening()
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(answer.count, 1)
        let firstFailure = try XCTUnwrap(session.openingFailure?.id)
        session.retryOpening()
        await session.waitForOpening()
        XCTAssertNotEqual(session.openingFailure?.id, firstFailure)
        XCTAssertEqual(answer.count, 2)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), broken)
        await session.shutdown()
    }

    func testCancelledQueuedShortcutKeepsAcceptedEditsAndNBTInput() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Held replacement", count: 1)
        let session = try await open(fixture, dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        let replacementBytes = try Data(contentsOf: replacement)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Replacement worker is held")
        let holding = Task {
            try await setup.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        session.chooseShortcut(replacement)
        try await wait { setup.outstanding == 2 }
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        session.cancelOpening()
        gate.signal()
        try await holding.value
        await session.waitForOpening()
        XCTAssertEqual(answer.count, 1)
        XCTAssertNil(session.openingFailure)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), replacementBytes)
        await session.shutdown()
    }

    func testVariantAndResourceReloadFailuresKeepTheCurrentWork() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let options = try LaunchOptions(["--no-cache", "--assets", fixture.root.appendingPathComponent("missing-client.jar").path])
        let session = try await open(fixture, dialogs: answer.dialogs, options: options)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: true)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        await session.chooseStructureView(paletteIndex: 99)?.value
        XCTAssertNotNil(session.openingFailure)
        XCTAssertEqual(answer.count, 1)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        session.dismissOpeningFailure()
        let changed = await session.changeResources(client: session.chosenClient, packs: [])
        XCTAssertFalse(changed)
        XCTAssertNil(session.openingFailure)
        XCTAssertEqual(answer.count, 1)
        XCTAssertTrue(SceneLoadingState(session: session).failed)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testFailedAndCancelledReplacementKeepUnsavedPlayerDrafts() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Player replacement", count: 1)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        try await makeDirty(editing, nbt: false)
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        let playerText = session.players.text
        let playerRevision = session.players.revision
        let before = await snapshot(editing)
        let renderer = session.renderer
        let region = scenario.world.appendingPathComponent("region/r.0.0.mca")
        let regionBytes = try Data(contentsOf: region)
        for cancelled in [false, true] {
            let replacement = scenario.world.appendingPathComponent(cancelled ? "replacement.nbt" : "broken.nbt")
            if cancelled {
                try StructureFormat.write(
                    BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [0], objects: []), to: replacement)
            } else {
                try Data([1, 2, 3]).write(to: replacement)
            }
            session.dismissOpeningFailure()
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            var holding: Task<Void, Error>?
            if cancelled {
                let occupied = expectation(description: "Player replacement worker is held")
                holding = Task {
                    try await setup.run {
                        occupied.fulfill()
                        gate.wait()
                    }
                }
                await fulfillment(of: [occupied], timeout: 3)
            }
            session.chooseShortcut(replacement)
            if cancelled {
                try await wait { setup.outstanding == 2 }
                session.cancelOpening()
                gate.signal()
                try await holding?.value
            } else {
                try await wait { session.openingFailure != nil && session.openingStage == nil }
            }
            await session.waitForOpening()
            try await assertRetained(session, editing: editing, renderer: renderer, before: before)
            XCTAssertEqual(session.players.text, playerText)
            XCTAssertEqual(session.players.revision, playerRevision)
            XCTAssertTrue(session.players.hasUnacceptedInput)
            XCTAssertFalse(session.players.hasUnsavedChanges)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
            XCTAssertEqual(try Data(contentsOf: region), regionBytes)
        }
        XCTAssertEqual(answer.count, 2)
        await session.shutdown()
    }

    func testLitematicOpenOffersRegionChoiceOnlyWhenCombiningRegionsFails() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        func popup(in view: NSView) -> NSPopUpButton? {
            (view as? NSPopUpButton) ?? view.subviews.lazy.compactMap { popup(in: $0) }.first
        }
        var choices: [[String]] = []
        let answer = Answer()
        let dialogs = WindowDialogs { window, complete in
            let picker = window.contentView.flatMap { popup(in: $0) }
            choices.append(picker?.itemTitles ?? [])
            picker?.selectItem(withTitle: "Right")
            complete(answer.value)
        }
        let session = try await open(fixture, dialogs: dialogs)
        defer { session.stop() }
        let previous = try XCTUnwrap(session.editing)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
        let base = try LitematicFormat.root(value)
        let left = try XCTUnwrap(base["Regions"]?["Selection"])
        let right = try NBTPath("Position.x").replacing(in: left, with: .int(1))
        let path = fixture.root.appendingPathComponent("regions.litematic")
        let disjoint = try NBTPath("Regions").replacing(in: base, with: .compound(["Left": left, "Right": right]))
        try StructureFormat.writeRoot(disjoint, to: path)

        session.open(path, preparedMaterials: MaterialLibrary(textures: [], layers: [:]))
        await session.waitForOpening()
        XCTAssertTrue(session.editing === previous)
        XCTAssertTrue(session.openingFailure?.message.contains("No textures") == true, session.details)
        XCTAssertTrue(choices.isEmpty)

        let overlapping = try NBTPath("Regions.Right.Position.x").replacing(in: disjoint, with: .int(0))
        try StructureFormat.writeRoot(overlapping, to: path)
        session.open(path, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        XCTAssertEqual(choices, [["Left", "Right"]])
        XCTAssertTrue(session.editing === previous)
        session.dismissOpeningFailure()
        answer.value = .alertFirstButtonReturn
        try await session.workshop.openForEditing(path)
        XCTAssertEqual(choices, [["Left", "Right"], ["Left", "Right"]])
        XCTAssertTrue(session.editing === previous)
        let isolate = try XCTUnwrap(session.workshop.activeEditor)
        XCTAssertNil(isolate.openingFailure, isolate.details)
        XCTAssertEqual(isolate.editing?.structure?.region, "Right")
        XCTAssertEqual(isolate.editing?.structure?.clipboard.state(.zero)?.name, "minecraft:stone")
        await session.shutdown()
    }

    func testCancelAndSuccessfulDontSaveReplacementRetireOnlyTheReadyOwner() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        let setup = WorkPool(name: "Successful replacement", count: 1)
        let session = try await open(fixture, dialogs: answer.dialogs, setup: setup)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let before = await snapshot(editing)
        let renderer = session.renderer
        let source = try Data(contentsOf: fixture.file)
        answer.value = .alertThirdButtonReturn
        let cancelled = await session.confirmClose(replacing: true)
        XCTAssertFalse(cancelled)
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        answer.value = .alertSecondButtonReturn
        let replacement = fixture.root.appendingPathComponent("replacement.nbt")
        try StructureFormat.write(fixture.value, to: replacement)
        let replacementBytes = try Data(contentsOf: replacement)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let occupied = expectation(description: "Successor preparation is held")
        let holding = Task {
            try await setup.run {
                occupied.fulfill()
                gate.wait()
            }
        }
        await fulfillment(of: [occupied], timeout: 3)
        session.chooseShortcut(replacement)
        try await wait { setup.outstanding == 2 }
        try await assertRetained(session, editing: editing, renderer: renderer, before: before)
        gate.signal()
        try await holding.value
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure, session.details)
        XCTAssertEqual(session.editing?.structure?.file, replacement)
        XCTAssertFalse(session.editing === editing)
        XCTAssertTrue(editing.retired)
        XCTAssertEqual(answer.count, 2)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        XCTAssertEqual(try Data(contentsOf: replacement), replacementBytes)
        await session.shutdown()
    }

    func testWorldOpenKeepsIsolateVisibleThroughFailureAndCancelAndSwitchesOnSuccess() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let setup = WorkPool(name: "Open world from Isolate", count: 1)
        let session = try await open(fixture, dialogs: Answer().dialogs, setup: setup)
        defer { session.stop() }
        let parent = try XCTUnwrap(session.editing)
        parent.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 2)))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let isolate = try XCTUnwrap(session.workshop.activeEditor)
        let editing = try XCTUnwrap(isolate.editing)
        let renderer = isolate.renderer
        isolate.camera.speed = 128
        let camera = isolate.cameraPresentation
        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        editing.perform { document, id in try await document.fill(.init(.zero, .zero), with: gold, id: id) }
        await editing.waitForAction()
        let before = await snapshot(editing)
        let materials = try TestResources.materials()

        let missingWorld = fixture.root.appendingPathComponent("missing-world", isDirectory: true)
        await isolate.openWorld(missingWorld, preparedMaterials: materials)
        session.exit.request()
        XCTAssertEqual(isolate.sheet, .exit)
        await session.waitForOpening()
        XCTAssertNotNil(session.openingFailure)
        XCTAssertTrue(isolate.openingOverWorkspace === session)
        XCTAssertTrue(session.workshop.activeEditor === isolate)
        XCTAssertTrue(session.editing === parent)
        XCTAssertTrue(session.exit.confirmationShown)
        XCTAssertEqual(isolate.sheet, .exit)
        XCTAssertEqual(session.application.pendingChanges.map(\.id), [.document(ObjectIdentifier(editing))])
        XCTAssertEqual(isolate.cameraPresentation, camera)
        try await assertRetained(isolate, editing: editing, renderer: renderer, before: before)
        session.exit.continueEditing()
        isolate.openingOverWorkspace?.dismissOpeningFailure()

        let temporaryWorld = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: temporaryWorld) }
        let world = fixture.root.appendingPathComponent("Replacement.zip", isDirectory: true)
        try FileManager.default.moveItem(at: temporaryWorld, to: world)
        let levelFile = world.appendingPathComponent("level.dat")
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Replacement")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: levelFile)
        for cancel in [true, false] {
            let gate = DispatchSemaphore(value: 0)
            defer { gate.signal() }
            let occupied = expectation(description: "World preparation waits")
            let holding = Task {
                try await setup.run {
                    occupied.fulfill()
                    gate.wait()
                }
            }
            await fulfillment(of: [occupied], timeout: 3)
            await isolate.openWorld(cancel ? world : levelFile, preparedMaterials: materials)
            try await wait { setup.outstanding == 2 }
            XCTAssertTrue(session.workshop.activeEditor === isolate)
            XCTAssertTrue(session.editing === parent)
            XCTAssertTrue(isolate.openingOverWorkspace === session)
            XCTAssertNotNil(isolate.displayedOpeningStage)
            XCTAssertFalse(isolate.canNavigateWorkspace)
            session.exit.request()
            XCTAssertEqual(isolate.sheet, .exit)
            if cancel { isolate.openingOverWorkspace?.cancelOpening() }
            gate.signal()
            try await holding.value
            await session.waitForOpening()
            XCTAssertNil(session.openingFailure, session.details)
            XCTAssertNil(isolate.openingOverWorkspace)
            XCTAssertTrue(session.exit.confirmationShown)
            XCTAssertEqual(session.application.pendingChanges.map(\.id), [.document(ObjectIdentifier(editing))])
            if cancel {
                XCTAssertTrue(session.workshop.activeEditor === isolate)
                XCTAssertTrue(session.editing === parent)
                XCTAssertEqual(isolate.sheet, .exit)
            } else {
                XCTAssertNil(session.workshop.activeEditor)
                XCTAssertEqual(session.sheet, .exit)
                XCTAssertNil(isolate.sheet)
                let opened = try XCTUnwrap(session.editing)
                XCTAssertFalse(opened === parent)
                XCTAssertNil(opened.structure)
                let openedWorld = await opened.document.archive.world
                XCTAssertEqual(URL(fileURLWithPath: openedWorld).resolvingSymlinksInPath().path, world.resolvingSymlinksInPath().path)
            }
            session.exit.continueEditing()
            XCTAssertFalse(session.exit.confirmationShown)
            if !cancel { session.workshop.resume(isolate) }
            XCTAssertTrue(session.workshop.activeEditor === isolate)
            XCTAssertTrue(session.isolatedDocument === isolate)
            XCTAssertEqual(isolate.cameraPresentation, camera)
            XCTAssertEqual(isolate.flightSpeed, 128)
            try await assertRetained(isolate, editing: editing, renderer: renderer, before: before)
        }
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure, session.details)
        let opened = try XCTUnwrap(session.editing)
        let openedWorld = await opened.document.archive.world
        XCTAssertEqual(URL(fileURLWithPath: openedWorld).resolvingSymlinksInPath().path, world.resolvingSymlinksInPath().path)
        XCTAssertNil(opened.structure)
        await session.shutdown()
    }

    func testFailedOpenStructureRetriesAndBrowsesFromTheRetainedIsolate() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let broken = fixture.root.appendingPathComponent("broken.nbt")
        let replacement = fixture.root.appendingPathComponent("corrected.nbt")
        try Data([1, 2, 3]).write(to: broken)
        try StructureFormat.write(fixture.value, to: replacement)
        var files = [broken, replacement]
        var panels: [String] = []
        var confirmations = 0
        let dialogs = WindowDialogs(fileSelection: { _ in files.isEmpty ? nil : files.removeFirst() }) { sheet, complete in
            if let panel = sheet as? NSOpenPanel {
                XCTAssertFalse(panel.isVisible)
                panels.append(panel.title)
                complete(.OK)
            } else {
                confirmations += 1
                complete(.alertSecondButtonReturn)
            }
        }
        let session = try await open(fixture, dialogs: dialogs)
        defer { session.stop() }
        let parent = try XCTUnwrap(session.editing)
        try await session.workshop.openForEditing(fixture.file)
        let isolate = try XCTUnwrap(session.workshop.activeEditor)
        let previous = try XCTUnwrap(isolate.editing)
        try await makeDirty(previous, nbt: false)
        let before = await snapshot(previous)
        let renderer = isolate.renderer

        session.workshop.openFile()
        try await wait { isolate.openingFailure != nil && !session.workshop.preparingEditor }
        let failure = try XCTUnwrap(isolate.openingFailure)
        XCTAssertEqual(failure.name, broken.lastPathComponent)
        XCTAssertNil(session.openingFailure)
        XCTAssertTrue(session.workshop.activeEditor === isolate)
        try await assertRetained(isolate, editing: previous, renderer: renderer, before: before)

        isolate.retryOpening()
        try await wait { isolate.openingFailure.map { $0.id != failure.id } == true && !session.workshop.preparingEditor }
        let retried = try XCTUnwrap(isolate.openingFailure)
        XCTAssertEqual(retried.details, failure.details)
        XCTAssertEqual(panels, ["Open structure"])
        XCTAssertEqual(confirmations, 0)
        try await assertRetained(isolate, editing: previous, renderer: renderer, before: before)

        isolate.browseOpening(failure.id)
        isolate.browseOpening(retried.id)
        try await wait { session.workshop.activeEditor !== isolate && !session.workshop.preparingEditor }
        XCTAssertEqual(panels, ["Open structure", "Open structure"])
        XCTAssertEqual(confirmations, 1)
        XCTAssertTrue(session.editing === parent)
        let ready = try XCTUnwrap(session.workshop.activeEditor)
        XCTAssertEqual(ready.editing?.structure?.file, replacement)
        XCTAssertNil(ready.openingFailure)
        XCTAssertNil(isolate.openingFailure)
        await session.shutdown()
    }

    func testBrowseAfterFailedLocateRetainsTheOriginalRecentWorld() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let missing = fixture.root.appendingPathComponent("moved-world", isDirectory: true)
        let broken = fixture.root.appendingPathComponent("unreadable-world", isDirectory: true)
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: broken.appendingPathComponent("level.dat"))
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level = world.appendingPathComponent("level.dat")
        try Deflater.encode(
            NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Located")])])), gzip: true
        ).write(to: level)
        var files = [broken, level]
        var panels: [String] = []
        let dialogs = WindowDialogs(fileSelection: { _ in files.isEmpty ? nil : files.removeFirst() }) { sheet, complete in
            guard let panel = sheet as? NSOpenPanel else {
                XCTFail("Expected the Locate world picker")
                complete(.cancel)
                return
            }
            XCTAssertFalse(panel.isVisible)
            XCTAssertTrue(panel.message.contains(missing.path))
            panels.append(panel.title)
            complete(.OK)
        }
        let setup = WorkPool(name: "Locate test", count: 1)
        let session = try await open(fixture, dialogs: dialogs, setup: setup)
        defer { session.stop() }
        let previous = try XCTUnwrap(session.editing)
        session.preferences.recentWorlds = [missing.path]
        session.chooseShortcut(missing, available: false, kind: .world)
        try await wait { session.openingFailure != nil && session.openingStage == nil }
        let failure = try XCTUnwrap(session.openingFailure)
        XCTAssertEqual(failure.name, broken.lastPathComponent)
        XCTAssertTrue(session.editing === previous)
        XCTAssertEqual(session.preferences.recentWorlds, [missing.path])

        let occupied = expectation(description: "Locate preparation is held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let worker = Task {
            try await setup.run {
                occupied.fulfill()
                _ = release.wait(timeout: .now() + 10)
            }
        }
        await fulfillment(of: [occupied], timeout: 5)
        session.browseOpening(failure.id)
        XCTAssertNotNil(session.client)
        try await wait { session.openingStage != nil }
        XCTAssertTrue(session.editing === previous)
        XCTAssertEqual(session.preferences.recentWorlds, [missing.path])
        release.signal()
        try await worker.value
        await session.waitForOpening()
        XCTAssertFalse(session.editing === previous, session.details)
        XCTAssertEqual(panels, ["Locate world", "Locate world"])
        XCTAssertNil(session.openingFailure, session.details)
        XCTAssertNil(try XCTUnwrap(session.editing).structure)
        XCTAssertEqual(
            session.preferences.recentWorlds.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }, [world.resolvingSymlinksInPath().path])
        await session.shutdown()
    }

    func testSaveBeforeAFailedReplacementKeepsTheSavedHistory() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        answer.value = .alertFirstButtonReturn
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let before = await editing.document.history()
        let replacement = fixture.root.appendingPathComponent("broken.nbt")
        let broken = Data([1, 2, 3])
        try broken.write(to: replacement)
        session.chooseShortcut(replacement)
        try await wait { session.openingFailure != nil && session.openingStage == nil }
        await session.waitForOpening()
        XCTAssertTrue(session.editing === editing)
        let state = await editing.document.status()
        let history = await editing.document.history()
        XCTAssertFalse(state.isDirty)
        XCTAssertTrue(state.canUndo)
        XCTAssertEqual(history.entries, before.entries)
        XCTAssertEqual(history.cursor, before.cursor)
        XCTAssertEqual(answer.count, 1)
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(.zero), .air)
        XCTAssertEqual(saved.state(.init(x: 1, y: 0, z: 0))?.name, "minecraft:glass")
        XCTAssertEqual(try Data(contentsOf: replacement), broken)
        await session.shutdown()
    }

    func testFileChooserAndReplacementConfirmationCancelKeepAReadyPreview() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        answer.value = .alertThirdButtonReturn
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 0, z: 0)))
        editing.blockTransform.rotate(around: .y, quarters: 1, from: .identity, in: editing)
        await editing.blockTransform.waitUntilIdle()
        let preview = try XCTUnwrap(editing.preview)
        let before = await snapshot(editing)
        let menus = ApplicationMenu(session: session)
        let fileMenu = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        let open = try XCTUnwrap(fileMenu.item(withTitle: "Open…"))
        withExtendedLifetime(menus) { fileMenu.performActionForItem(at: fileMenu.index(of: open)) }
        try await wait { answer.panels == 1 }
        XCTAssertEqual(answer.panels, 1)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        let closing = await session.confirmClose(replacing: true)
        XCTAssertFalse(closing)
        XCTAssertEqual(answer.count, 1)
        XCTAssertEqual(editing.preview?.selection, preview.selection)
        try await assertRetained(session, editing: editing, renderer: session.renderer, before: before)
        await session.shutdown()
    }

    func testUniversalOpenUsesTheSamePickerAndCanReopenTheCurrentStructure() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let source = fixture.file
        var panels = 0
        let dialogs = WindowDialogs(fileSelection: { _ in source }) { sheet, reply in
            guard let panel = sheet as? NSOpenPanel else {
                reply(.alertThirdButtonReturn)
                return
            }
            panels += 1
            XCTAssertEqual(panel.title, "Open")
            XCTAssertTrue(panel.canChooseDirectories)
            XCTAssertTrue(panel.canChooseFiles)
            XCTAssertEqual(panel.allowedContentTypes, FileDiscovery.openTypes)
            reply(.OK)
        }
        let root = try await open(fixture, dialogs: dialogs)
        try await root.workshop.openForEditing(source)
        let previous = try XCTUnwrap(root.workshop.activeEditor)
        let menus = ApplicationMenu(session: root)
        let file = try XCTUnwrap(menus.root.item(withTitle: "File")?.submenu)
        let open = try XCTUnwrap(file.item(withTitle: "Open…"))
        withExtendedLifetime(menus) { file.performActionForItem(at: file.index(of: open)) }
        try await wait { root.workshop.activeEditor !== previous && !root.workshop.busy }
        XCTAssertEqual(panels, 1)
        XCTAssertEqual(root.workshop.activeEditor?.editing?.structure?.file, source)
        await root.shutdown()
    }

    func testChangedDocumentRejectsAStaleReplacementAnswer() async throws {
        let responses: [NSApplication.ModalResponse] = [.alertFirstButtonReturn, .alertSecondButtonReturn]
        for response in responses {
            try await assertStaleReplacementAnswer(response)
        }
    }

    private func assertStaleReplacementAnswer(_ response: NSApplication.ModalResponse) async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let source = try Data(contentsOf: fixture.file)
        let shown = expectation(description: "Replacement confirmation is held")
        var reply: WindowDialogs.Completion?
        let dialogs = WindowDialogs { _, completion in
            reply = completion
            shown.fulfill()
        }
        let session = try await open(fixture, dialogs: dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let confirming = Task { await session.confirmClose(replacing: true) }
        await fulfillment(of: [shown], timeout: 3)
        let point = BlockPosition(x: 2, y: 0, z: 0)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .air, id: UUID())
        let before = await snapshot(editing)
        reply?(response)
        let accepted = await confirming.value
        XCTAssertFalse(accepted)
        try await assertRetained(session, editing: editing, renderer: session.renderer, before: before)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testReplacementSaveWaitsForTheApplyAlreadyInProgress() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let answer = Answer()
        answer.value = .alertFirstButtonReturn
        let session = try await open(fixture, dialogs: answer.dialogs)
        defer { session.stop() }
        let editing = try XCTUnwrap(session.editing)
        try await makeDirty(editing, nbt: false)
        let point = BlockPosition(x: 2, y: 0, z: 0)
        let state = BlockState(name: "minecraft:gold_block", properties: [:])
        let entered = expectation(description: "Apply is in progress")
        let gate = BrushPathReadGate(entered)
        editing.perform(label: "Apply block") { document, id in
            await gate.wait()
            try Task.checkCancellation()
            return try await document.fill(BlockSelection(point, point), with: state, id: id)
        }
        await fulfillment(of: [entered], timeout: 3)
        let checking = expectation(description: "Replacement is waiting for Apply")
        var checked = false
        let confirming = Task {
            await session.confirmClose(replacing: true) {
                if !checked {
                    checked = true
                    checking.fulfill()
                }
                return true
            }
        }
        await fulfillment(of: [checking], timeout: 3)
        XCTAssertEqual(answer.count, 0)
        await gate.release()
        let accepted = await confirming.value
        XCTAssertTrue(accepted)
        XCTAssertEqual(answer.count, 1)
        let saved = try StructureFormat.read(fixture.file)
        XCTAssertEqual(saved.state(point), state)
        let clean = await editing.document.status()
        XCTAssertFalse(clean.isDirty)
        XCTAssertTrue(clean.canUndo)
        await session.shutdown()
    }

    private func open(
        _ fixture: EditorFeedbackFixture, dialogs: WindowDialogs, setup: WorkPool = WorkPool(name: "Replacement setup", count: 1), options: LaunchOptions? = nil
    ) async throws -> DocumentSession {
        let session = DocumentSession(options: options ?? fixture.session.options, dialogs: dialogs, setup: setup)
        session.open(fixture.file, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        return session
    }

    private func makeDirty(_ editing: EditingSession, nbt: Bool) async throws {
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        let point = BlockPosition(x: 1, y: 0, z: 0)
        _ = try await editing.document.fill(BlockSelection(point, point), with: .init(name: "minecraft:glass", properties: [:]), id: UUID())
        await editing.refreshStatus()
        if nbt {
            let chest = BlockPosition(x: 5, y: 1, z: 5)
            editing.choose(chest, extending: false)
            await editing.waitForSelection()
            editing.inspectBlock()
            await editing.waitForDataChange()
            let root = try SNBT.decode(editing.objectModel.objectNBT)
            editing.objectModel.objectNBT = try SNBT.encode(NBTPath("CustomChest").replacing(in: root, with: .long(9_007_199_254_740_993)))
            XCTAssertTrue(editing.objectModel.dataInput.isDirty)
        }
        let state = await editing.document.status()
        XCTAssertTrue(state.isDirty)
        XCTAssertTrue(state.canUndo)
    }

    private func snapshot(_ editing: EditingSession) async -> Snapshot {
        Snapshot(
            digest: await editing.document.snapshot().stateDigest, history: await editing.document.history(), nbt: editing.objectModel.objectNBT,
            draftRevision: editing.objectModel.dataInput.revision)
    }

    private func assertRetained(_ session: DocumentSession, editing: EditingSession, renderer: MetalRenderer?, before: Snapshot) async throws {
        XCTAssertTrue(session.editing === editing)
        XCTAssertTrue(session.renderer === renderer)
        XCTAssertFalse(editing.retired)
        let digest = await editing.document.snapshot().stateDigest
        let history = await editing.document.history()
        XCTAssertEqual(digest, before.digest)
        XCTAssertEqual(history, before.history)
        XCTAssertEqual(editing.objectModel.objectNBT, before.nbt)
        XCTAssertEqual(editing.objectModel.dataInput.revision, before.draftRevision)
        let status = await editing.document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
    }

    private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertTrue(condition(), "The requested replacement did not reach its expected stage")
    }
}
