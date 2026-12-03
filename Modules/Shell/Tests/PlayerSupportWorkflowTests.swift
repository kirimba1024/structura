import DataEditing
import Document
import Formats
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class PlayerSupportWorkflowTests: XCTestCase {
    func testPlayerPreviewKeepsInputsAndApplyRecordsOneUndoableChange() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        session.openPlayerDataEditor()
        let context = try XCTUnwrap(session.playerSaveContext)
        XCTAssertTrue(session.showsApplyControls)
        let before = session.players.text
        let properties = session.players.propertyInput(for: scenario.player.id)
        await properties.refresh(before, player: true, dataVersion: 3955)
        let health = try XCTUnwrap(properties.fields.first { $0.path == [.key("Health")] })
        properties.edit("12", property: health)
        let input = properties.snapshot
        let count = editing.statusModel.history.entries.count
        session.refreshPlayerDataPreview(context)
        await session.playerData.wait()
        XCTAssertEqual(session.players.text, before)
        XCTAssertEqual(properties.snapshot, input)
        XCTAssertEqual(editing.statusModel.history.entries.count, count)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(try SNBT.decode(session.players.text)["Health"], .float(12))
        XCTAssertFalse(properties.hasChanges)
        XCTAssertEqual(editing.statusModel.history.entries.count, count + 1)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, before)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    func testPlayerRawHistoryKeepsTheAcceptedTextAfterSaveAndReload() async throws {
        for reload in [false, true] {
            let scenario = try PlayerSaveScenario(nested: false, rich: true)
            defer { scenario.remove() }
            let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
            session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            await session.players.loadIfNeeded()
            session.openPlayerDataEditor()
            _ = try XCTUnwrap(session.playerSaveContext)
            let before = session.players.text
            let key = try NBTPath("CustomPlayer")
            let change = try key.replacing(in: scenario.player.player, with: .long(43))
            let canonical = try SNBT.encode(change)
            let raw = " " + canonical.replacingOccurrences(of: "\n", with: "") + " "
            session.players.text = raw
            EditorCommand.apply.perform(in: session)
            await session.waitForDataAcceptance()
            XCTAssertEqual(editing.statusModel.history.entries.count, 1)
            XCTAssertTrue(session.players.text.utf8.elementsEqual(raw.utf8))
            await session.savePlayerData()
            if reload { await session.reloadPlayers() }
            XCTAssertFalse(session.players.hasUnsavedChanges)
            XCTAssertTrue(session.players.text.utf8.elementsEqual(raw.utf8))

            editing.undo()
            await editing.waitForAction()
            XCTAssertTrue(session.players.text.utf8.elementsEqual(before.utf8))
            XCTAssertTrue(session.players.hasUnsavedChanges)
            editing.redo()
            await editing.waitForAction()
            XCTAssertTrue(session.players.text.utf8.elementsEqual(raw.utf8))
            XCTAssertFalse(session.players.hasUnsavedChanges)
            let stored = try XCTUnwrap(PlayerStorage.list(scenario.world).first { $0.id == scenario.player.id })
            XCTAssertEqual(stored.player, change)
            if reload {
                let external = try key.replacing(in: stored.player, with: .long(44))
                try PlayerStorage.save(stored, external)
                await session.reloadPlayers()
                XCTAssertEqual(session.players.acceptedData(for: stored.id)?.player.player, external)
                XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            }
            await session.shutdown()
        }
    }

    func testInvalidRawPositionKeepsTheProfileAndHistoryThroughApplyMoveRestoreAndSave() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = try await openPlayer(scenario)
        let editing = try XCTUnwrap(session.editing)
        let player = scenario.player
        let before = session.players.text
        let path = try NBTPath("Pos")
        let invalid = try SNBT.encode(path.replacing(in: player.player, with: .list(type: 5, [.float(100), .float(70), .float(200)])))
        session.players.text = invalid

        func verifyRefusal() throws {
            XCTAssertTrue(session.players.status.contains("Player Pos must contain three Double values"), session.players.status)
            let accepted = try XCTUnwrap(session.players.acceptedData(for: player.id))
            XCTAssertEqual(accepted.text, before)
            XCTAssertEqual(accepted.player.player, player.player)
            XCTAssertTrue(session.players.text.utf8.elementsEqual(invalid.utf8))
            XCTAssertTrue(session.players.hasUnacceptedInput)
            XCTAssertFalse(session.players.hasUnsavedChanges)
            XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
            XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        }

        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        try verifyRefusal()
        let destination = PlayerDestination(position: SIMD3(101, 71, 201), dimension: player.dimension)
        for action: PlayerSupportAction in [.move(destination), .restoreInventory(scenario.file, enderChest: false)] {
            let applied = await session.applyPlayerSupport(action, id: player.id)
            XCTAssertFalse(applied)
            try verifyRefusal()
        }
        await session.savePlayerData()
        try verifyRefusal()

        let valid = try path.replacing(in: player.player, with: .list(type: 6, [.double(100), .double(70), .double(200)]))
        session.players.text = try SNBT.encode(valid)
        EditorCommand.apply.perform(in: session)
        await session.waitForDataAcceptance()
        XCTAssertEqual(session.players.acceptedData(for: player.id)?.player.position, SIMD3(100, 70, 200))
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        await session.savePlayerData()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.player, valid)
        await session.shutdown()
    }

    func testUnchangedMoveAndRestoreKeepExactRawAndRedoBeforeRealChanges() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = try await openPlayer(scenario)
        let editing = try XCTUnwrap(session.editing)
        let player = scenario.player
        let key = try NBTPath("CustomPlayer")
        let baseline = try key.replacing(in: player.player, with: .long(43))
        let raw = " " + (try SNBT.encode(baseline)).replacingOccurrences(of: "\n", with: "") + " "
        session.players.text = raw
        try await session.players.acceptInventoryInput(for: player.id)
        await session.savePlayerData()
        let saved = try Data(contentsOf: scenario.file)

        let future = try key.replacing(in: baseline, with: .long(44))
        session.players.text = try SNBT.encode(future)
        try await session.players.acceptInventoryInput(for: player.id)
        editing.undo()
        await editing.waitForAction()
        let cursor = editing.editHistory.cursor
        let entries = editing.statusModel.history.entries.map(\.id)
        XCTAssertTrue(editing.editHistory.canRedo)

        let position = try XCTUnwrap(player.position)
        let destination = PlayerDestination(position: position, dimension: player.dimension)
        for action: PlayerSupportAction in [
            .move(destination), .restoreInventory(scenario.file, enderChest: false), .restoreInventory(scenario.file, enderChest: true),
        ] {
            let applied = await session.applyPlayerSupport(action, id: player.id)
            XCTAssertTrue(applied, session.players.status)
            XCTAssertTrue(session.players.text.utf8.elementsEqual(raw.utf8))
            XCTAssertEqual(session.players.acceptedData(for: player.id)?.player.player, baseline)
            XCTAssertFalse(session.players.hasUnsavedChanges)
            XCTAssertFalse(session.players.hasUnacceptedInput)
            XCTAssertEqual(editing.editHistory.cursor, cursor)
            XCTAssertEqual(editing.statusModel.history.entries.map(\.id), entries)
            XCTAssertTrue(editing.editHistory.canRedo)
            XCTAssertEqual(try Data(contentsOf: scenario.file), saved)
        }
        editing.redo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.acceptedData(for: player.id)?.player.player, future)
        editing.undo()
        await editing.waitForAction()

        let moved = PlayerDestination(position: position + SIMD3(1, 0, 0), dimension: player.dimension)
        let applied = await session.applyPlayerSupport(.move(moved), id: player.id)
        XCTAssertTrue(applied, session.players.status)
        XCTAssertEqual(editing.editHistory.cursor, cursor + 1)
        let afterMove = try XCTUnwrap(session.players.acceptedData(for: player.id)?.player)
        XCTAssertEqual(afterMove.position, moved.position)
        let backup = scenario.file.deletingLastPathComponent().appendingPathComponent(scenario.file.lastPathComponent + "_old")
        try Deflater.encode(NBTWriter.encode(scenario.updated), gzip: true).write(to: backup)
        let restored = await session.applyPlayerSupport(.restoreInventory(backup, enderChest: false), id: player.id)
        XCTAssertTrue(restored, session.players.status)
        XCTAssertEqual(editing.editHistory.cursor, cursor + 2)
        XCTAssertEqual(session.players.acceptedData(for: player.id)?.player.player["Inventory"], scenario.updated["Inventory"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.acceptedData(for: player.id)?.player.player, afterMove.player)
        editing.undo()
        await editing.waitForAction()
        XCTAssertTrue(session.players.text.utf8.elementsEqual(raw.utf8))
        XCTAssertFalse(session.players.hasUnsavedChanges)
        await session.shutdown()
    }

    func testRestoreVerifiesTheOpenRawUUIDAndSavesToTheOriginalProfileFile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let id = scenario.player.id
        guard case .compound(var fields) = scenario.player.player else { return XCTFail("Player compound") }
        fields["UUID"] = .ints(EntityIdentity(uuid: try XCTUnwrap(UUID(uuidString: id))).words)
        let original = NBT.compound(fields)
        let originalBytes = try Deflater.encode(NBTWriter.encode(original), gzip: true)
        try originalBytes.write(to: scenario.file)
        let session = try await openPlayer(scenario)
        let editing = try XCTUnwrap(session.editing)
        let newUUID = NBT.ints([0, 0, 0, 12])
        fields["UUID"] = newUUID
        let input = try SNBT.encode(.compound(fields))
        session.players.text = input

        let rejected = await session.applyPlayerSupport(.restoreInventory(scenario.file, enderChest: false), id: id)
        XCTAssertFalse(rejected)
        XCTAssertTrue(session.players.status.contains("different player"), session.players.status)
        XCTAssertTrue(session.players.text.utf8.elementsEqual(input.utf8))
        XCTAssertEqual(session.players.acceptedData(for: id)?.player.player, original)
        XCTAssertTrue(session.players.hasUnacceptedInput)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: scenario.file), originalBytes)

        fields["Inventory"] = scenario.updated["Inventory"]
        let recovered = NBT.compound(fields)
        let backup = scenario.world.appendingPathComponent("backup.dat")
        let backupBytes = try Deflater.encode(NBTWriter.encode(recovered), gzip: true)
        try backupBytes.write(to: backup)
        let accepted = await session.applyPlayerSupport(.restoreInventory(backup, enderChest: false), id: id)
        XCTAssertTrue(accepted, session.players.status)
        XCTAssertEqual(session.players.acceptedData(for: id)?.player.player, recovered)
        XCTAssertFalse(session.players.hasUnacceptedInput)
        XCTAssertEqual(editing.statusModel.history.entries.count, 1)
        XCTAssertEqual(try Data(contentsOf: scenario.file), originalBytes)
        await session.savePlayerData()
        let stored = try XCTUnwrap(PlayerStorage.list(scenario.world).first)
        XCTAssertEqual(stored.id, id)
        XCTAssertEqual(stored.file, scenario.player.file)
        XCTAssertEqual(stored.player, recovered)
        XCTAssertEqual(try Data(contentsOf: backup), backupBytes)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        await session.shutdown()
    }

    func testHistoryShowsOnlyTheCurrentDimensionAndUsesExactPlayerSnapshots() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let nether = scenario.world.appendingPathComponent("DIM-1")
        let region = "region/r.0.0.mca"
        try FileManager.default.createDirectory(at: nether.appendingPathComponent("region"), withIntermediateDirectories: true)
        try FileManager.default.linkItem(at: scenario.world.appendingPathComponent(region), to: nether.appendingPathComponent(region))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(nether, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        XCTAssertEqual(session.dimensionID, "minecraft:the_nether", session.details)
        await session.players.loadIfNeeded()
        session.openPlayerDataEditor()
        _ = try XCTUnwrap(session.playerSaveContext)
        let id = scenario.player.id

        func apply(_ value: NBT) async throws {
            session.players.text = try SNBT.encode(value)
            EditorCommand.apply.perform(in: session)
            await session.waitForDataAcceptance()
            XCTAssertEqual(session.players.acceptedData(for: id)?.player.player, value, session.players.status)
        }

        let namedNether = NBT.string("minecraft:the_nether")
        let cases: [(before: NBT?, after: NBT?, canFrame: Bool)] = [
            (nil, nil, false), (namedNether, namedNether, true), (.int(-1), namedNether, true),
        ]
        for variant in cases {
            let original = try XCTUnwrap(session.players.acceptedData(for: id)?.player.player)
            guard case .compound(var fields) = original else { return XCTFail("Player compound") }
            if fields["Dimension"] != variant.before {
                fields["Dimension"] = variant.before
                try await apply(.compound(fields))
            }
            let before = try XCTUnwrap(session.players.acceptedData(for: id)?.player)
            let position = try XCTUnwrap(before.position)
            let moved = position + SIMD3(3.125, 0, 0)
            fields["Dimension"] = variant.after
            fields["Pos"] = .list(type: 6, [.double(moved.x), .double(moved.y), .double(moved.z)])
            try await apply(.compound(fields))

            let history = editing.statusModel.history
            let entry = try XCTUnwrap(history.entries.last)
            let pair = try XCTUnwrap(editing.editHistory.inspectPlayer(entry))
            XCTAssertEqual(pair.0.position, position)
            XCTAssertEqual(pair.1.position, moved)
            XCTAssertEqual(pair.0.data["Foreign"]?["empty"], .list(type: 4, []))
            XCTAssertEqual(pair.1.data["Foreign"]?["empty"], .list(type: 4, []))
            let camera = session.cameraPresentation
            var framed: BlockSelection?
            editing.inspectHistory(entry) {
                framed = $0
                session.frameHistory($0)
            }
            await editing.historyInspectionWork.wait()
            if variant.canFrame {
                let preview = try XCTUnwrap(editing.historyInspection, editing.historyInspectionDetail)
                XCTAssertEqual(framed, preview.bounds)
                XCTAssertEqual(preview.entry.commandID, entry.commandID)
            } else {
                XCTAssertNil(editing.historyInspection)
                XCTAssertNil(framed)
                XCTAssertEqual(session.cameraPresentation, camera)
                XCTAssertTrue(editing.historyInspectionDetail.contains("belongs to another dimension"), editing.historyInspectionDetail)
            }
            XCTAssertEqual(editing.statusModel.history, history)
            editing.undo()
            await editing.waitForAction()
            XCTAssertEqual(session.players.acceptedData(for: id)?.player.player, before.player)
            XCTAssertEqual(editing.statusModel.history.cursor, history.cursor - 1)
        }
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        await session.shutdown()
    }

    private func openPlayer(_ scenario: PlayerSaveScenario) async throws -> DocumentSession {
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        session.openPlayerDataEditor()
        _ = try XCTUnwrap(session.playerSaveContext)
        return session
    }

    func testRejectedBackupKeepsUnacceptedInventoryInputAndProfileText() async throws {
        let scenario = try PlayerSaveScenario(nested: true, rich: true)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.loadIfNeeded()
        let selected = await players.choose(scenario.player.id)
        XCTAssertTrue(selected)
        let input = players.inventoryInput(for: scenario.player.id).editor(key: "Inventory", path: [], dataVersion: 3955)
        let entries = try InventoryEditing.items(scenario.player.player, key: "Inventory")
        input.choose(3, entries: Dictionary(uniqueKeysWithValues: entries.map { ($0["Slot"]!.integer!, $0) }))
        input.countText = "9"
        let text = players.text
        let folder = scenario.world.appendingPathComponent("backup")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("level.dat")
        guard case .compound(var data) = scenario.player.player else { return XCTFail("Player compound") }
        data["UUID"] = .string("not-a-uuid")
        let root = try NBTPath(components: [.key("Data"), .key("Player")]).replacing(in: scenario.player.root, with: .compound(data))
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: file)
        do {
            _ = try await players.applySupport(.restoreInventory(file, enderChest: false), for: scenario.player.id)
            XCTFail("A malformed backup was accepted")
        } catch { XCTAssertTrue(error.localizedDescription.contains("UUID")) }
        XCTAssertEqual(players.text, text)
        XCTAssertEqual(input.countText, "9")
        XCTAssertTrue(input.hasInputChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testMoveAndInventoryRecoveryUseDraftHistoryThenSaveOnlyTheSelectedProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        await session.players.loadIfNeeded()
        let chosen = await session.players.choose(scenario.player.id)
        XCTAssertTrue(chosen)
        let before = session.players.text
        session.showPlayer(scenario.player)
        await session.waitForPlayerGeometry()
        let destination = AsyncTestCheckpoint(PlayerDestination(position: SIMD3(-20.125, 82.5, 9.25), dimension: "minecraft:the_nether"))
        var completed: [Bool] = []
        XCTAssertTrue(session.requestPlayerSupport(.move(destination.value), id: scenario.player.id) { completed.append($0) })
        XCTAssertFalse(session.requestPlayerSupport(.move(destination.value), id: scenario.player.id))
        await session.dataWork.waitForAcceptance()
        XCTAssertEqual(completed, [true], session.players.status)
        XCTAssertEqual(try SNBT.decode(session.players.text)["Dimension"], .string(destination.value.dimension))
        XCTAssertNil(session.scenePlayer.displayed)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(session.players.text, before)
        XCTAssertEqual(session.scenePlayer.displayed?.dimension, "minecraft:overworld")
        editing.redo()
        await editing.waitForAction()
        XCTAssertNil(session.scenePlayer.displayed)
        let afterMove = session.players.text
        session.players.text = try SNBT.encode(scenario.updated)
        try await session.players.acceptInventoryInput(for: scenario.player.id)
        let restored = await session.applyPlayerSupport(.restoreInventory(scenario.file, enderChest: false), id: scenario.player.id)
        XCTAssertTrue(restored, session.players.status)
        XCTAssertEqual(
            try SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player)["Inventory"], scenario.player.player["Inventory"])
        editing.undo()
        await editing.waitForAction()
        XCTAssertEqual(try SNBT.decode(session.players.text).preservingEmptyListTypes(from: scenario.player.player)["Inventory"], scenario.updated["Inventory"])
        session.players.text = afterMove
        let saved = await session.players.save()
        XCTAssertTrue(saved, session.players.status)
        XCTAssertEqual(try PlayerStorage.list(scenario.world).first?.dimension, destination.value.dimension)
        await session.shutdown()
    }

    func testLateSupportActionCannotReplaceANewerDraft() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.loadIfNeeded()
        let gate = expectation(description: "Worker held")
        let release = DispatchSemaphore(value: 0)
        let held = Task {
            try await players.worker.run {
                gate.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [gate], timeout: 5)
        let started = expectation(description: "Support action started")
        let action = Task {
            started.fulfill()
            return try await players.applySupport(.move(.init(position: SIMD3(1, 80, 2), dimension: "minecraft:overworld")), for: scenario.player.id)
        }
        await fulfillment(of: [started], timeout: 5)
        players.text = try SNBT.encode(scenario.updated)
        release.signal()
        _ = try await held.value
        do {
            _ = try await action.value
            XCTFail("Accepted an outdated player action")
        } catch {}
        XCTAssertEqual(try SNBT.decode(players.text)["Inventory"], scenario.updated["Inventory"])
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }

    func testRecoveryKeepsDifferentEmptyListTypesThroughUndoRedoAndSave() async throws {
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        await session.players.loadIfNeeded()
        let path = NBTPath(components: [.key("Inventory"), .index(1), .key("components"), .key("mod:foreign"), .key("empty")])
        let root = try path.replacing(in: scenario.player.root, with: .list(type: 2, []))
        let backup = scenario.file.deletingLastPathComponent().appendingPathComponent(scenario.file.lastPathComponent + "_old")
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: backup)
        let restored = await session.applyPlayerSupport(.restoreInventory(backup, enderChest: false), id: scenario.player.id)
        XCTAssertTrue(restored, session.players.status)
        XCTAssertTrue(session.players.hasUnsavedChanges)
        XCTAssertEqual(path.value(in: try XCTUnwrap(session.players.selected).player), .list(type: 2, []))
        editing.undo()
        await editing.waitForAction()
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(path.value(in: try XCTUnwrap(session.players.selected).player), .list(type: 4, []))
        editing.redo()
        await editing.waitForAction()
        XCTAssertTrue(session.players.hasUnsavedChanges)
        let saved = await session.players.save()
        XCTAssertTrue(saved, session.players.status)
        XCTAssertEqual(path.value(in: try XCTUnwrap(PlayerStorage.list(scenario.world).first).player), .list(type: 2, []))
        XCTAssertEqual(try Data(contentsOf: backup), try Deflater.encode(NBTWriter.encode(root), gzip: true))
        await session.shutdown()
    }

    func testGoToDeathMovesTheCameraAndKeepsTheProfileDraft() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        await session.players.loadIfNeeded()
        guard case .compound(var fields) = scenario.player.player else { return XCTFail("Player compound") }
        fields["LastDeathLocation"] = .compound(["pos": .ints([-14, 65, 9]), "dimension": .string("minecraft:overworld")])
        session.players.text = try SNBT.encode(.compound(fields))
        try await session.players.acceptInventoryInput(for: scenario.player.id)
        let draft = session.players.text
        let previous = session.camera.position
        session.openPlayerDataEditor()
        await session.goToLastDeath(id: scenario.player.id)
        try verifyDeathNavigation(session, scenario: scenario, previous: previous, draft: draft)

        let held = expectation(description: "Profile worker held")
        let started = expectation(description: "Last death navigation started")
        let release = DispatchSemaphore(value: 0)
        let blocker = Task {
            try await session.players.worker.run {
                held.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [held], timeout: 5)
        let navigation = Task {
            started.fulfill()
            await session.goToLastDeath(id: scenario.player.id)
        }
        await fulfillment(of: [started], timeout: 5)
        session.openTools(.history)
        let camera = session.camera.position
        release.signal()
        try await blocker.value
        await navigation.value
        XCTAssertEqual(session.toolWorkspace, .history)
        XCTAssertEqual(session.camera.position, camera)
        await session.shutdown()
    }

    private func verifyDeathNavigation(_ session: DocumentSession, scenario: PlayerSaveScenario, previous: SIMD3<Double>, draft: String) throws {
        XCTAssertEqual(session.dataEditor?.playerID, scenario.player.id)
        XCTAssertEqual(session.dataEditor?.tab, .properties)
        XCTAssertNotEqual(session.camera.position, previous)
        let toward = SIMD3<Double>(session.camera.forward) * 8
        let target = session.camera.position + toward
        XCTAssertEqual(target.x, -14, accuracy: 0.001)
        XCTAssertEqual(target.y, 65.9, accuracy: 0.001)
        XCTAssertEqual(target.z, 9, accuracy: 0.001)
        XCTAssertEqual(session.players.text, draft)
        let bytes = try Data(contentsOf: scenario.file)
        XCTAssertEqual(bytes, scenario.original)
    }

    func testGoToDeathOpensTheSavedDimensionWithoutChangingTheProfile() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let nether = scenario.world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: scenario.world.appendingPathComponent("region"), to: nether.appendingPathComponent("region"))
        guard case .compound(var fields) = scenario.player.root else { return XCTFail("Player compound") }
        fields["LastDeathLocation"] = .compound(["pos": .ints([-14, 65, 9]), "dimension": .string("minecraft:the_nether")])
        let original = try Deflater.encode(NBTWriter.encode(.compound(fields)), gzip: true)
        try original.write(to: scenario.file)
        var confirmations = 0
        let dialogs = WindowDialogs { _, reply in
            confirmations += 1
            reply(.alertSecondButtonReturn)
        }
        let session = DocumentSession(
            options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]), dialogs: dialogs)
        session.open(scenario.world, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        await session.players.loadIfNeeded()
        let region = scenario.world.appendingPathComponent("region/r.0.0.mca")
        let regionBytes = try Data(contentsOf: region)
        let editing = try XCTUnwrap(session.editing)
        _ = try await editing.document.fill(BlockSelection(.zero, .zero), with: .air, id: UUID())
        await session.goToLastDeath(id: scenario.player.id)
        XCTAssertEqual(confirmations, 1)
        XCTAssertEqual(session.dimensionID, "minecraft:the_nether", session.details)
        XCTAssertTrue(session.showsScene)
        let target = session.camera.position + SIMD3<Double>(session.camera.forward) * 8
        XCTAssertEqual(target.x, -14, accuracy: 0.001)
        XCTAssertEqual(target.y, 65.9, accuracy: 0.001)
        XCTAssertEqual(target.z, 9, accuracy: 0.001)
        XCTAssertFalse(session.players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), original)
        XCTAssertEqual(try Data(contentsOf: region), regionBytes)
        await session.shutdown()
    }

    func testReopeningTheSameWorldRejectsAnOldSupportResult() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let players = PlayerSession()
        players.world = scenario.world
        await players.loadIfNeeded()
        let held = expectation(description: "Worker held")
        let started = expectation(description: "Support started")
        let release = DispatchSemaphore(value: 0)
        let blocker = Task {
            try await players.worker.run {
                held.fulfill()
                release.wait()
            }
        }
        await fulfillment(of: [held], timeout: 5)
        let action = Task {
            started.fulfill()
            return try await players.applySupport(.move(.init(position: SIMD3(1, 80, 2), dimension: "minecraft:the_nether")), for: scenario.player.id)
        }
        await fulfillment(of: [started], timeout: 5)
        players.world = scenario.world
        release.signal()
        _ = try await blocker.value
        do {
            _ = try await action.value
            XCTFail("Accepted an old world action")
        } catch { XCTAssertTrue(error is CancellationError) }
        await players.loadIfNeeded()
        XCTAssertEqual(players.selected?.player, scenario.player.player)
        XCTAssertFalse(players.hasUnsavedChanges)
        XCTAssertEqual(try Data(contentsOf: scenario.file), scenario.original)
    }
}
