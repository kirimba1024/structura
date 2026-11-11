import Document
import Editing
import Formats
import Inspection
import MapsCore
import Meshing
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class InspectionWorkflowTests: XCTestCase {
    func testUnderwaterPlantAndFishArePickedThroughWaterButNotThroughStone() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let states = [
            BlockState.air, BlockState(name: "minecraft:water", properties: [:]), BlockState(name: "minecraft:kelp", properties: [:]),
            BlockState(name: "minecraft:stone", properties: [:]),
        ]
        var indices = [UInt16](repeating: 0, count: 4096)
        for x in 0..<8 { indices[x + 4 * 16 + 3 * 256] = 1 }
        indices[6 + 4 * 16 + 3 * 256] = 2
        let fish = try WorldEntity.read(
            .list(
                type: 10,
                [
                    .compound([
                        "id": .string("minecraft:salmon"), "Pos": .list(type: 6, [.double(4.5), .double(3), .double(4.5)]), "UUID": .ints([1, 2, 3, 4]),
                    ])
                ]))[0]
        let column = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: states, indices: indices)], sourceBytes: 0, fingerprint: 0)
        let ray = BlockRay(origin: SIMD3(0.5, 3.2, 4.5), direction: SIMD3(1, 0, 0))
        let plant = try await ray.hit { $0 == address ? column : nil }
        XCTAssertEqual(plant?.position, BlockPosition(x: 6, y: 3, z: 4))
        var withFish = column
        withFish.entities = [fish]
        let populated = withFish
        let target = try await ray.target { $0 == address ? populated : nil }
        guard case .entity(let picked) = target else { return XCTFail("Water must not intercept the fish") }
        XCTAssertEqual(picked, fish)
        indices[2 + 4 * 16 + 3 * 256] = 3
        let blocked = ChunkColumn(
            address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: states, indices: indices)], sourceBytes: 0, fingerprint: 0,
            entities: [fish])
        let behind = try await ray.target { $0 == address ? blocked : nil }
        guard case .block(let hit) = behind else { return XCTFail("Stone must occlude the fish") }
        XCTAssertEqual(hit.position.x, 2)
    }

    func testInventoryEditingPreservesItemComponentsAndUnknownContainerFields() throws {
        let components = NBT.compound(["minecraft:custom_name": .string("Treasure"), "minecraft:damage": .int(3)])
        let root = NBT.compound([
            "id": .string("minecraft:chest"), "keepPacked": .byte(0), "CustomField": .long(123),
            "Items": .list(type: 10, [.compound(["Slot": .byte(2), "id": .string("minecraft:diamond_sword"), "count": .int(1), "components": components])]),
        ])
        let updated = try InventoryEditing.update(root, slot: 2, item: "minecraft:diamond_sword", count: 4, dataVersion: 3955)
        XCTAssertEqual(updated["CustomField"], root["CustomField"])
        let item = try InventoryEditing.items(updated)[0]
        XCTAssertEqual(item["components"], components)
        XCTAssertEqual(item["count"], .int(4))
        let emptied = try InventoryEditing.update(updated, slot: 2, item: "minecraft:diamond_sword", count: 0, dataVersion: 3955)
        XCTAssertTrue(try InventoryEditing.items(emptied).isEmpty)
        XCTAssertTrue(InventoryEditing.containsInventory(root))
        XCTAssertFalse(InventoryEditing.containsInventory(.compound(["id": .string("minecraft:sculk_sensor")])))
    }

    @MainActor func testExplicitQuitCanBeCancelledAndReturnsToFlight() throws {
        let session = DocumentSession(options: try LaunchOptions([]))
        session.input.active = true
        session.input.prefersLook = false
        session.escapeWorkspace()
        session.startLooking()
        XCTAssertTrue(session.input.prefersLook)
        session.escapeWorkspace()
        XCTAssertNil(session.sheet)
        XCTAssertFalse(session.exit.closed)
        session.exit.request()
        XCTAssertEqual(session.sheet, .exit)
        XCTAssertFalse(session.input.active)
        XCTAssertFalse(session.exit.closed)
        session.exit.continueEditing()
        XCTAssertNil(session.sheet)
        XCTAssertTrue(session.input.prefersLook)
    }

    func testAllCatalogSpatialStatesRoundTripThroughTurnsAndMirrors() throws {
        let catalog = try BlockCatalog.shared.get()
        for (id, definition) in catalog.blocks {
            for (key, values) in definition.properties where SpatialProperty(rawValue: key) != nil || BlockDirection(rawValue: key) != nil {
                for value in values {
                    var properties = definition.defaults
                    properties[key] = value
                    let original = BlockState(name: id, properties: properties)
                    var rotated = original
                    for _ in 0..<4 { rotated = try BlockTransform(axis: .y, mirror: false).state(rotated) }
                    XCTAssertEqual(rotated, original, id)
                    for axis in [BlockAxis.x, .z] {
                        let transform = BlockTransform(axis: axis, mirror: true)
                        XCTAssertEqual(try transform.state(transform.state(original)), original, id)
                    }
                }
            }
        }
    }

    func testStampAppliesImmediatelyWithoutPreviewAndUndoReversesEachCopy() async throws {
        try await StampFixture.verify()
    }

    func testStampPreviewChangesNothingUntilApplyAndCanBeCancelled() async throws {
        try await StampFixture.verifyPreview()
    }

    func testDisplayedPlayerParticipatesInPickingAndIsOccludedBySolidBlocks() async throws {
        let player = try XCTUnwrap(
            WorldEntity.read(
                .list(type: 10, [.compound(["id": .string("minecraft:player"), "Pos": .list(type: 6, [.double(4.5), .double(3), .double(4.5)])])])
            ).first)
        var ray = BlockRay(origin: SIMD3(0.5, 3.2, 4.5), direction: SIMD3(1, 0, 0))
        ray.additionalEntities = [player]
        let address = ColumnAddress(x: 0, z: 0)
        let empty = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        let target = try await ray.target { $0 == address ? empty : nil }
        guard case .entity(let selected) = target else { return XCTFail("The displayed player must be selectable") }
        XCTAssertEqual(selected, player)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[2 + 4 * 16 + 3 * 256] = 1
        let solid = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [BlockState.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)], sourceBytes: 0,
            fingerprint: 0)
        let occluded = try await ray.target { $0 == address ? solid : nil }
        guard case .block(let hit) = occluded else { return XCTFail("The player behind stone must stay occluded") }
        XCTAssertEqual(hit.position.x, 2)
    }

    @MainActor func testUnfinishedTerrainClearsThePreviousTargetWithoutFillingIssuesOrBecomingAir() async throws {
        let fixture = try TerrainFailureScenario()
        defer { fixture.remove() }
        let store = WorldStore(world: fixture.world)
        let document = WorldDocument(world: fixture.world) { try await store.documentSource($0) }
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        inspection.connect(document)
        inspection.update(BlockRay(origin: SIMD3(481.5, 20, 0.5), direction: SIMD3(0, -1, 0)), entities: false)
        await inspection.waitUntilIdle()
        XCTAssertNotNil(inspection.block)
        let point = TerrainFailureScenario.unfinished
        let ray = BlockRay(origin: SIMD3(Double(point.x * 16) + 0.5, 20, Double(point.z * 16) + 0.5), direction: SIMD3(0, -1, 0))
        for _ in 0..<3 {
            inspection.update(ray, entities: false)
            await inspection.waitUntilIdle()
            XCTAssertEqual(inspection.label, "Minecraft has not finished generating this area")
            XCTAssertNil(inspection.block)
            XCTAssertNil(inspection.entity)
            XCTAssertNil(inspection.outline)
        }
        XCTAssertTrue(issues.issues.isEmpty, issues.details)
        do {
            _ = try await document.column(point)
            XCTFail("Unfinished data must not become an empty column")
        } catch WorldError.notGenerated {}
        let history = await document.history()
        XCTAssertTrue(history.entries.isEmpty)
    }

    @MainActor func testClearedInspectionRejectsALateUnfinishedTerrainStatus() async throws {
        let began = expectation(description: "Read started")
        let waiting = expectation(description: "Waiting for the original inspection")
        let gate = InspectionReadGate(began: began)
        let issues = IssueLog(directory: nil)
        let inspection = SceneInspection()
        inspection.issues = issues
        inspection.connect(
            WorldDocument(world: URL(fileURLWithPath: "/in-memory/unfinished-hover")) { _ in
                await gate.wait()
                throw WorldError.notGenerated
            })
        inspection.update(BlockRay(origin: SIMD3(1.5, 20, 1.5), direction: SIMD3(0, -1, 0)), entities: false)
        await fulfillment(of: [began], timeout: 3)
        let completion = Task {
            waiting.fulfill()
            await inspection.waitUntilIdle()
        }
        await fulfillment(of: [waiting], timeout: 3)
        inspection.clear()
        await gate.release()
        await completion.value
        XCTAssertTrue(inspection.label.isEmpty)
        XCTAssertNil(inspection.block)
        XCTAssertNil(inspection.outline)
        XCTAssertTrue(issues.issues.isEmpty)
    }

    @MainActor func testRecentWorldFilesStayOutOfIssuesAndRepeatOpensAndDimensionsKeepOneInformationRecord() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(20), "SpawnZ": .int(8)])])
        let metadata = world.appendingPathComponent("level.dat")
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: metadata)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)], ofItemAtPath: metadata.path)
        let nether = world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether.appendingPathComponent("region"), withIntermediateDirectories: true)
        let logs = world.appendingPathComponent("logs")
        let issues = IssueLog(directory: logs)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]), issues: issues)
        let materials = try TestResources.materials()
        for directory in [world, nether, world] {
            session.open(directory, preparedMaterials: materials)
            await session.waitForOpening()
            let editing = try XCTUnwrap(session.editing, session.details)
            XCTAssertTrue(editing.statusModel.fileMessage.isEmpty, editing.statusModel.fileMessage)
            XCTAssertNil(editing.statusModel.saveNotice)
            XCTAssertFalse(issues.issues.contains { $0.text.contains("World files changed") })
        }
        await session.shutdown()
        await issues.journal?.waitUntilIdle()
        let records = try String(contentsOf: logs.appendingPathComponent("actions.jsonl"), encoding: .utf8).split(separator: "\n")
            .map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: String]) }
            .filter { $0["label"] == "Recent world files" }
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records.first?["status"], "information")
        XCTAssertEqual(records.first?["world"], world.standardizedFileURL.path)
        XCTAssertTrue(records.first?["files"]?.contains("r.0.0.mca") == true)
    }

    @MainActor func testPlayerGoToAndInventorySavePreserveUnknownPlayerAndWorldData() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let player = NBT.compound([
            "Pos": .list(type: 6, [.double(8), .double(70), .double(8)]), "Dimension": .string("minecraft:overworld"), "CustomPlayer": .long(42),
            "Inventory": .list(type: 10, []),
        ])
        let root = NBT.compound(["Data": .compound(["Player": player, "DataVersion": .int(3955), "LevelName": .string("Keep me")]), "CustomRoot": .long(99)])
        let file = world.appendingPathComponent("level.dat")
        try Deflater.encode(NBTWriter.encode(root), gzip: true).write(to: file)
        let saved = try XCTUnwrap(PlayerStorage.list(world).first)
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("editor-draft").path]))
        session.open(world)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing, session.details)
        await session.goToPlayer(saved)?.value
        let target = SIMD3<Double>(8, 70.9, 8)
        let displacement = target - session.camera.position
        let distance = sqrt(displacement.x * displacement.x + displacement.y * displacement.y + displacement.z * displacement.z)
        XCTAssertGreaterThan(distance, 4)
        XCTAssertLessThan(distance, 12)
        let viewport = session.sceneViewportSize
        let camera = CameraSnapshot(
            position: session.camera.position, forward: session.camera.forward, aspect: Float(viewport.width / viewport.height), inputAt: nil)
        let projected = try XCTUnwrap(camera.project(target))
        XCTAssertEqual(projected.x, Float((session.scenePanelWidth - session.sceneRightPanelWidth) / viewport.width), accuracy: 0.02)
        XCTAssertEqual(projected.y, 0, accuracy: 0.05)
        XCTAssertFalse(session.input.prefersLook)
        await session.shutdown()
        let updated = try InventoryEditing.update(saved.player, slot: 0, item: "minecraft:diamond", count: 12, dataVersion: 3955, key: "Inventory")
        try PlayerStorage.save(saved, updated)
        let reopened = try XCTUnwrap(PlayerStorage.list(world).first)
        XCTAssertEqual(reopened.root["CustomRoot"], .long(99))
        XCTAssertEqual(reopened.root["Data"]?["LevelName"], .string("Keep me"))
        XCTAssertEqual(reopened.player["CustomPlayer"], .long(42))
        XCTAssertEqual(try InventoryEditing.items(reopened.player, key: "Inventory").first?["count"], .int(12))
        XCTAssertThrowsError(try PlayerStorage.save(saved, updated))
    }
}

private actor InspectionReadGate {
    let began: XCTestExpectation
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(began: XCTestExpectation) { self.began = began }

    func wait() async {
        began.fulfill()
        guard !released else { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}

@MainActor private final class StampFixture {
    let world: URL
    let document: WorldDocument
    let editing: EditingSession
    let glass = BlockState(name: "minecraft:glass", properties: [:])
    let first = BlockPosition(x: 2, y: 20, z: 2)
    let second = BlockPosition(x: 8, y: 20, z: 8)

    init() throws {
        world = try makeTestWorld()
        let store = WorldStore(world: world)
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        editing = EditingSession(document: document) { _ in }
    }

    static func verify() async throws {
        let fixture = try StampFixture()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        fixture.editing.brushModel.applyImmediately = true
        fixture.prepare()
        XCTAssertTrue(fixture.editing.isStamping)
        XCTAssertNil(fixture.editing.preview)
        XCTAssertFalse(fixture.editing.placement.followsCursor)
        let initial = await fixture.identifiers()
        XCTAssertEqual(initial, ["minecraft:air", "minecraft:air"])
        try fixture.editing.stamp(at: fixture.first)
        await fixture.editing.waitForAction()
        let firstCopy = await fixture.identifiers()
        XCTAssertEqual(firstCopy, [fixture.glass.identifier, "minecraft:air"])
        XCTAssertNil(fixture.editing.preview)
        try fixture.editing.stamp(at: fixture.second)
        await fixture.editing.waitForAction()
        let secondCopy = await fixture.identifiers()
        XCTAssertEqual(secondCopy, [fixture.glass.identifier, fixture.glass.identifier])
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let oneUndone = await fixture.identifiers()
        XCTAssertEqual(oneUndone, firstCopy)
        XCTAssertTrue(fixture.editing.isStamping)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let bothUndone = await fixture.identifiers()
        XCTAssertEqual(bothUndone, initial)
        await fixture.editing.finish()
    }

    static func verifyPreview() async throws {
        let fixture = try StampFixture()
        defer { try? FileManager.default.removeItem(at: fixture.world) }
        fixture.prepare()
        let original = await fixture.identifiers()
        try fixture.editing.stamp(at: fixture.first)
        XCTAssertNotNil(fixture.editing.preview)
        let pending = await fixture.identifiers()
        XCTAssertEqual(pending, original)
        fixture.editing.cancel()
        XCTAssertNil(fixture.editing.preview)
        fixture.prepare()
        try fixture.editing.stamp(at: fixture.first)
        fixture.editing.apply()
        await fixture.editing.waitForAction()
        let accepted = await fixture.identifiers()
        XCTAssertEqual(accepted, [fixture.glass.identifier, "minecraft:air"])
        XCTAssertTrue(fixture.editing.isStamping)
        fixture.editing.undo()
        await fixture.editing.waitForAction()
        let undone = await fixture.identifiers()
        XCTAssertEqual(undone, original)
        await fixture.editing.finish()
    }

    func prepare() {
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [glass], indices: [0], objects: [])
        editing.retainClipboard(clipboard)
        editing.choose(first, extending: false)
        editing.paste(stamping: true)
    }

    func identifiers() async -> [String] {
        let column = try? await document.column(first.column)
        return [first, second].map { point in
            (column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15) ?? BlockState.air).identifier
        }
    }
}
