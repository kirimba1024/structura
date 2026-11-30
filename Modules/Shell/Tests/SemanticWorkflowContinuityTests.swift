import AppKit
import Concurrency
import DataEditing
import Diagnostics
import Document
import Editing
import Formats
import Foundation
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class SemanticWorkflowContinuityTests: XCTestCase {
    func testBlockStateAndTypedNBTSharePreviewCancelApplyAndOneUndo() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(fixture.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let point = BlockPosition(x: 2, y: 1, z: 2)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForAction()
        let context = try XCTUnwrap(session.activeDataContext)
        XCTAssertTrue(session.showsApplyControls)
        let target = NBTEditInput.Target.block(point)
        let original = try XCTUnwrap(editing.objectModel.dataInput.capture(target))
        let originalColumn = try await editing.document.column(point.column)
        let originalData = try XCTUnwrap(originalColumn?.blockEntities.first { $0.position == point }?.data)
        let state = try BlockCatalog.resolve("minecraft:chest[facing=west]")
        editing.objectModel.dataInput.updateBlockState(at: point, to: state)
        var root = try SaveWorldFixture.fields(SNBT.decode(original.text))
        root["CustomName"] = .string("{\"text\":\"One draft\"}")
        editing.objectModel.objectNBT = try SNBT.encode(.compound(root))
        let expected = try XCTUnwrap(editing.objectModel.dataInput.capture(target))
        session.refreshDataPreview(context)
        await session.waitForDataPreview()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let before = await editing.document.status()
        XCTAssertFalse(before.isDirty)
        editing.cancel()
        XCTAssertTrue(editing.objectModel.dataInput.matches(expected))
        session.refreshDataPreview(context)
        await session.waitForDataPreview()
        await editing.previewWork.wait()
        EditorCommand.apply.perform(in: session)
        await editing.waitForAction()
        let changedColumn = try await editing.document.column(point.column)
        let column = try XCTUnwrap(changedColumn)
        XCTAssertEqual(column.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), state)
        let object = try XCTUnwrap(column.blockEntities.first { $0.position == point })
        XCTAssertEqual(object.data["CustomName"], root["CustomName"])
        XCTAssertEqual(object.data["test:container"], SaveWorldFixture.typed)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertFalse(editing.objectModel.dataInput.isDirty)
        editing.undo()
        await editing.waitForAction()
        let restoredColumn = try await editing.document.column(point.column)
        let restored = try XCTUnwrap(restoredColumn)
        XCTAssertEqual(restored.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), original.baselineState)
        XCTAssertEqual(restored.blockEntities.first { $0.position == point }?.data, originalData)
        await session.shutdown()
    }

    func testStateOnlyDraftAndStaleBlockKeepTheSameAcceptanceGuarantees() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let document = fixture.document()
        let editing = EditingSession(document: document) { _ in }
        let point = SaveWorldFixture.point
        editing.choose(point, extending: false)
        editing.inspectBlock()
        await editing.waitForAction()
        let target = NBTEditInput.Target.block(point)
        let original = try XCTUnwrap(editing.objectModel.dataInput.capture(target))
        XCTAssertTrue(original.text.isEmpty)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.objectModel.dataInput.updateBlockState(at: point, to: glass)
        try await editing.acceptObjectData(entities: false)
        let changed = try await document.column(point.column)
        XCTAssertEqual(changed?.sections[point.section]?.state(1, 1, 1), glass)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        editing.inspectBlock()
        await editing.waitForAction()
        editing.objectModel.dataInput.updateBlockState(at: point, to: glass)
        let input = try XCTUnwrap(editing.objectModel.dataInput.capture(target))
        _ = try await document.fill(.init(point, point), with: .air, id: UUID())
        let before = await document.snapshot()
        editing.proposeNBT(immediately: false)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.objectModel.dataInput.matches(input))
        let after = await document.snapshot()
        XCTAssertEqual(after.stateDigest, before.stateDigest)
        await editing.finish()
    }

    func testGroupNBTChangesOnlyChosenRootsAndPreservesTheEntityBetweenThem() async throws {
        func entity(_ id: Int, x: Double, passengers: [NBT] = []) throws -> WorldEntity {
            let data: NBT = .compound([
                "id": .string("minecraft:sheep"), "UUID": .ints([0, 0, 0, Int32(id)]),
                "Pos": .list(type: 6, [.double(x), .double(2.25), .double(2.5)]), "Health": .float(13),
                "Passengers": .list(type: 10, passengers), "mod:opaque": SaveWorldFixture.typed,
            ])
            return try XCTUnwrap(WorldEntity.read(.list(type: 10, [data]), dataVersion: 3955).first)
        }
        let passenger = try entity(4, x: 1.5)
        let first = try entity(1, x: 1.5, passengers: [passenger.data])
        let middle = try entity(2, x: 3.5)
        let last = try entity(3, x: 5.5)
        let fixture = try ScenarioFixture(size: SIMD3(16, 8, 8), entities: [first.data, middle.data, last.data])
        defer { fixture.remove() }
        let document = try await fixture.document()
        let editing = EditingSession(document: document) { _ in }
        editing.setApplyImmediately(false)
        try await editing.selectEntities([first, last])
        editing.objectModel.nbtPath = "Health"
        editing.objectModel.nbtValue = "5f"
        let before = await document.snapshot()
        editing.proposeNBTBatch(scope: .entities)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        editing.cancel()
        let cancelled = await document.snapshot()
        XCTAssertEqual(cancelled.stateDigest, before.stateDigest)
        editing.proposeNBTBatch(scope: .entities)
        await editing.waitForAction()
        await editing.previewWork.wait()
        editing.apply()
        await editing.waitForAction()
        let value = try await document.readSelection(fixture.value.selection(at: .zero))
        let roots = try XCTUnwrap(EntityIdentity.indexed(value.entities ?? []))
        XCTAssertEqual(roots[try XCTUnwrap(EntityIdentity(first.data))]?["Health"], .float(5))
        XCTAssertEqual(roots[try XCTUnwrap(EntityIdentity(last.data))]?["Health"], .float(5))
        XCTAssertEqual(roots[try XCTUnwrap(EntityIdentity(middle.data))], middle.data)
        XCTAssertEqual(roots[try XCTUnwrap(EntityIdentity(first.data))]?["Passengers"], first.data["Passengers"])
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        editing.undo()
        await editing.waitForAction()
        let restored = await document.snapshot()
        XCTAssertEqual(restored.stateDigest, before.stateDigest)
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(editing.selectedGroup?.entities.first?.data["Health"], .float(5))
        await editing.finish()
    }

    func testDiscardingOnePlayerKeepsAnotherProfilesPendingInventoryAndHistory() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        var other = try SaveWorldFixture.fields(scenario.player.root)
        other["Name"] = .string("Bea")
        let otherFile = scenario.file.deletingLastPathComponent().appendingPathComponent("aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.dat")
        let bytes = try Deflater.encode(NBTWriter.encode(.compound(other)), gzip: true)
        try bytes.write(to: otherFile)
        let dialogs = WindowDialogs { _, completion in completion(.alertFirstButtonReturn) }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: dialogs)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        let first = scenario.player.id
        let second = try XCTUnwrap(session.players.profiles.first { $0.file.lastPathComponent == otherFile.lastPathComponent }).id
        let choseFirst = await session.players.choose(first)
        XCTAssertTrue(choseFirst)
        let movedFirst = await session.applyPlayerSupport(.move(.init(position: SIMD3(1, 80, 2), dimension: "minecraft:overworld")), id: first)
        XCTAssertTrue(movedFirst)
        let choseSecond = await session.players.choose(second)
        XCTAssertTrue(choseSecond)
        let movedSecond = await session.applyPlayerSupport(.move(.init(position: SIMD3(3, 81, 4), dimension: "minecraft:overworld")), id: second)
        XCTAssertTrue(movedSecond)
        let input = session.players.inventoryInput(for: second).editor(key: "Inventory", path: [], dataVersion: 3955)
        input.choose(3, entries: [3: scenario.player.player["Inventory"]!.items[0]])
        input.countText = "19"
        let secondText = session.players.documentText(for: second)
        let stale = session.players.revision
        input.countText = "20"
        XCTAssertThrowsError(try session.players.discardChanges(for: first, expectedRevision: stale))
        input.countText = "19"
        let pending = input.snapshot
        await session.discardPlayerChanges(first)
        XCTAssertFalse(session.players.hasUnsavedChanges(for: first))
        XCTAssertTrue(session.players.hasUnsavedChanges(for: second))
        XCTAssertEqual(session.players.documentText(for: second), secondText)
        XCTAssertEqual(input.snapshot, pending)
        XCTAssertEqual(session.players.chosen, second)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        XCTAssertEqual(try Data(contentsOf: otherFile), bytes)
        await session.shutdown()
    }

    func testCrashReportSurvivesInspectingTwoLocationsAndClearsWithItsDocument() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        let materials = try TestResources.java1211Materials()
        session.open(fixture.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let report = session.crashReport
        report.text = "-- Block entity --\nBlock location: (2,1,2)\n-- Block --\nBlock location: (1,1,1)\n"
        report.useCurrentDimension = true
        let text = report.text
        session.openTools(.diagnostics)
        report.parse(in: session)
        await report.wait()
        let hints = report.hints
        XCTAssertEqual(hints.count, 2)
        XCTAssertEqual(hints.map(\.target), [.block, .block])
        let first = try XCTUnwrap(hints.first)
        let selection = editing.selection
        report.goTo(first, in: session)
        XCTAssertEqual(session.toolWorkspace, .diagnostics)
        XCTAssertEqual(editing.selection, selection)
        let reached = session.camera.position + SIMD3<Double>(session.camera.forward) * 8
        let expected = first.position.vector + 0.5
        for axis in 0..<3 { XCTAssertEqual(reached[axis], expected[axis], accuracy: 0.001) }
        for hint in hints {
            report.inspect(hint, in: session, editing: editing)
            await report.wait()
            await editing.waitForAction()
            XCTAssertEqual(session.activeDataContext?.id, report.returnContext)
            XCTAssertNotNil(session.activeDataContext, report.status)
            XCTAssertEqual(report.inspectedHint, hint.id)
            session.openTools(.diagnostics)
            XCTAssertEqual(report.text, text)
            XCTAssertEqual(report.hints, hints)
            XCTAssertTrue(report.useCurrentDimension)
        }

        report.inspect(first, in: session, editing: editing)
        session.openTools(.history)
        await report.wait()
        XCTAssertEqual(session.toolWorkspace, .history)
        XCTAssertNil(session.activeDataContext)
        session.openTools(.diagnostics)

        report.text = "-- Block --\nBlock location: (4,1,4)\n"
        XCTAssertTrue(report.hints.isEmpty)
        XCTAssertNil(report.returnContext)
        XCTAssertFalse(report.useCurrentDimension)
        XCTAssertFalse(report.available(first, in: session))
        let camera = session.camera.position
        report.goTo(first, in: session)
        report.inspect(first, in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(session.toolWorkspace, .diagnostics)
        report.parse(in: session)
        await report.wait()
        XCTAssertEqual(report.hints.map(\.position), [BlockPosition(x: 4, y: 1, z: 4)])
        let replacement = try XCTUnwrap(report.hints.first)
        XCTAssertFalse(report.available(replacement, in: session))
        report.goTo(replacement, in: session)
        report.inspect(replacement, in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertNil(session.dataEditor)
        report.useCurrentDimension = true
        XCTAssertTrue(report.available(replacement, in: session))
        session.open(fixture.world, preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertTrue(report.text.isEmpty)
        XCTAssertTrue(report.hints.isEmpty)
        XCTAssertNil(report.returnContext)
        await session.shutdown()
    }

    func testCrashReportInspectKeepsTheTargetClassWhenBlocksAndEntitiesShareAnID() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:tnt")
        defer { fixture.remove() }
        let source = fixture.value
        let block = BlockPosition(x: 4, y: 1, z: 4)
        var indices = source.indices
        indices[block.x + block.z * source.size.x + block.y * source.size.x * source.size.z] = UInt32(source.palette.count)
        let clipboard = BlockClipboard(
            dataVersion: source.dataVersion, size: source.size, palette: source.palette + [.init(name: "minecraft:tnt", properties: [:])], indices: indices,
            objects: source.objects, entities: [try XCTUnwrap(source.entities?.first)])
        try StructureFormat.write(clipboard, to: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing, session.details)
        session.openTools(.diagnostics)
        let report = session.crashReport
        report.text = """
            -- Entity --
            Entity Type: minecraft:tnt
            Entity's Block location: (4,1,4)
            -- Entity --
            Entity Type: minecraft:tnt
            Entity's Block location: (2,1,2)
            -- Block --
            Block Type: minecraft:tnt
            Block location: (4,1,4)
            """
        report.useCurrentDimension = true
        report.parse(in: session)
        await report.wait()
        guard report.hints.count == 3 else { return XCTFail("Expected three report locations") }

        let previousSelection = editing.selection
        report.inspect(report.hints[0], in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(session.toolWorkspace, .diagnostics)
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(editing.selection, previousSelection)
        XCTAssertTrue(report.status.contains("reported entity is not at this location"))

        report.inspect(report.hints[1], in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(session.dataEditor?.target, .entities)
        XCTAssertEqual(editing.selectedEntity?.id, "minecraft:tnt")
        XCTAssertEqual(editing.selection?.lower, report.hints[1].position)

        session.openTools(.diagnostics)
        report.inspect(report.hints[2], in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(session.dataEditor?.target, .block)
        XCTAssertNil(editing.selectedEntity)
        XCTAssertEqual(editing.selection?.lower, block)
        await session.shutdown()
    }

    func testOpeningCrashReportsChecksActualBytesAndKeepsThePreviousReportOnRefusalOrStop() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        try fixture.prepareForOpening()
        let file = fixture.world.appendingPathComponent("crash-report.txt")
        let dialogs = WindowDialogs(fileSelection: { _ in file }) { panel, finish in
            XCTAssertTrue(panel is NSOpenPanel)
            finish(.OK)
        }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), dialogs: dialogs)
        session.open(fixture.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        session.openTools(.diagnostics)
        let worker = WorkPool(name: "Crash report file read", count: 1)
        let report = CrashReportReview(worker: worker)
        report.text = "Location: (1,1,1)"
        report.useCurrentDimension = true
        let previous = "Location: (2,1,2)\nMinecraft report"
        try Data(previous.utf8).write(to: file)
        report.open(in: session, editing: editing)
        await report.wait()
        XCTAssertEqual(report.text, previous)
        XCTAssertFalse(report.useCurrentDimension)
        report.parse(in: session)
        await report.wait()
        let oldHints = report.hints
        let oldHint = try XCTUnwrap(oldHints.first)
        XCTAssertFalse(report.available(oldHint, in: session))
        report.useCurrentDimension = true
        XCTAssertTrue(report.available(oldHint, in: session))

        let limit = 1 << 20
        for (data, problem) in [(Data(repeating: 0x61, count: limit + 1), "1 MiB"), (Data([0xff]), "UTF-8")] {
            try data.write(to: file)
            report.open(in: session, editing: editing)
            await report.wait()
            XCTAssertTrue(report.status.contains(problem), report.status)
            XCTAssertEqual(report.text, previous)
            XCTAssertEqual(report.hints, oldHints)
            XCTAssertTrue(report.useCurrentDimension)
        }

        let location = "Location: (4,1,4)\n"
        let exact = location + String(repeating: "a", count: limit - location.utf8.count)
        try Data(exact.utf8).write(to: file)
        let began = expectation(description: "Crash report worker held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let blocking = Task {
            try await worker.run {
                began.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [began], timeout: 5)
        report.open(in: session, editing: editing)
        try await waitForQueuedWork(worker, 2)
        report.stop()
        release.signal()
        try await blocking.value
        XCTAssertFalse(report.running)
        XCTAssertEqual(report.text, previous)
        XCTAssertEqual(report.hints, oldHints)
        XCTAssertTrue(report.useCurrentDimension)

        report.open(in: session, editing: editing)
        await report.wait()
        XCTAssertTrue(report.text == exact)
        XCTAssertEqual(report.text.utf8.count, limit)
        XCTAssertTrue(report.hints.isEmpty)
        XCTAssertFalse(report.useCurrentDimension)
        await session.shutdown()
    }

    func testUnreadableRecordDetailsFollowItsSelectionIndependentlyOfTheLog() async throws {
        let fixture = try QuarantineWorkflowFixture(count: 2)
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let review = QuarantineReview(worker: editing.files)
        await review.load(document: editing.document, center: SaveWorldFixture.first)
        let entries = try XCTUnwrap(review.query?.entries)
        XCTAssertEqual(entries.count, 2)
        let log = IssueLog(directory: nil, mode: .off)
        log.report("A separate log entry")
        for entry in entries {
            review.chosen = entry
            XCTAssertTrue(review.recordDetails.contains(entry.id))
            XCTAssertTrue(review.recordDetails.contains(entry.record.reason))
            XCTAssertFalse(review.recordDetails.contains("A separate log entry"))
        }
        log.clear()
        XCTAssertFalse(review.recordDetails.isEmpty)
        review.chosen = nil
        XCTAssertTrue(review.recordDetails.isEmpty)
        try fixture.verifyOriginal()
        await editing.finish()
    }
}
