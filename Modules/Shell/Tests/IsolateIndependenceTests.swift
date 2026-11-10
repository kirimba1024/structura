import Document
import Editing
import Formats
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class IsolateIndependenceTests: XCTestCase {
    func testNegativeWorldCoordinatesBecomeLocalWhileDirtySourceAndTypedDataStayIntact() async throws {
        try await verifyIndependentCapture(sourceUnavailable: false)
    }

    func testIsolateEditsAndSavesAfterTheSourceWorldBecomesUnavailable() async throws {
        try await verifyIndependentCapture(sourceUnavailable: true)
    }

    private func verifyIndependentCapture(sourceUnavailable: Bool) async throws {
        let fixture = try NegativeIsolationFixture()
        defer { fixture.remove() }
        let session = fixture.session
        let materials = try await Task.detached { try TestResources.materials() }.value
        session.open(fixture.world, preparedMaterials: materials)
        await session.waitForOpening()
        let original = try XCTUnwrap(session.editing)
        let document = original.document
        let pending = fixture.lower + BlockPosition(x: 3, y: 0, z: 0)
        original.perform { document, id in
            try await document.fill(BlockSelection(pending, pending), with: .init(name: "minecraft:gold_block", properties: [:]), id: id)
        }
        await original.waitForAction()
        XCTAssertTrue(original.statusModel.isDirty)
        XCTAssertEqual(original.statusModel.history.entries.count, 1)
        original.select(fixture.selection)
        let history = await document.history()
        let revision = await document.revision
        let camera = AsyncTestCheckpoint(session.cameraPresentation)
        let sourceBytes = try fixture.sourceBytes()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        XCTAssertTrue(child.isIsolatedWorkspace)
        XCTAssertFalse(child === session)
        XCTAssertFalse(copy.document === document)
        XCTAssertTrue(copy.isNewStructure)
        XCTAssertEqual(copy.documentBounds, BlockSelection(.zero, .init(x: 1, y: 1, z: 1)))
        XCTAssertEqual(copy.isolation?.lower, .zero)
        XCTAssertTrue(copy.statusModel.history.entries.isEmpty)
        XCTAssertNil(child.worldEnvironment)
        XCTAssertNil(child.inheritedEnvironment)
        XCTAssertNil(child.inheritedDimension)
        let temporary = try XCTUnwrap(copy.structure)
        XCTAssertFalse(temporary.isStored)
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.file.path))
        let captured = try await copy.document.readSelection(try XCTUnwrap(copy.documentBounds))
        try verifyTypedData(captured)
        await session.terrainDemand.wait()
        let coordinator = try XCTUnwrap(session.coordinator)
        let before = try await waitForTerrain(coordinator)
        if sourceUnavailable { try fixture.hideSource() }
        let point = BlockPosition(x: 1, y: 0, z: 1)
        let local = BlockSelection(point, point)
        for index in 0..<20 {
            let state = BlockState(name: index.isMultiple(of: 2) ? "minecraft:emerald_block" : "minecraft:diamond_block", properties: [:])
            copy.submit(.edit(RegionEdit(selection: local, state: state), label: "Fill"), immediately: false)
            await copy.previewWork.wait()
            XCTAssertNotNil(copy.preview)
            let beforeApply = await copy.document.history()
            XCTAssertEqual(beforeApply.entries.count, index)
            copy.apply()
            await copy.waitForAction()
            await copy.isolationWork.wait()
            let afterApply = await copy.document.history()
            XCTAssertEqual(afterApply.entries.count, index + 1)
        }
        let changed = try await copy.document.readSelection(local)
        XCTAssertEqual(changed.state(.zero)?.name, "minecraft:diamond_block")
        let accepted = await copy.document.history()
        XCTAssertEqual(accepted.entries.count, 20)
        copy.undo()
        await copy.waitForAction()
        await copy.isolationWork.wait()
        let undone = try await copy.document.readSelection(local)
        XCTAssertEqual(undone.state(.zero)?.name, "minecraft:emerald_block")
        copy.redo()
        await copy.waitForAction()
        await copy.isolationWork.wait()
        let output = fixture.root.appendingPathComponent("isolated.nbt")
        try await copy.saveAccepted(refreshView: false, destination: output)
        let saved = try StructureFormat.read(output)
        XCTAssertEqual(saved.size, SIMD3(2, 2, 2))
        XCTAssertEqual(saved.state(point)?.name, "minecraft:diamond_block")
        try verifyTypedData(saved)
        XCTAssertFalse(copy.isNewStructure)
        XCTAssertFalse(copy.statusModel.isDirty)
        let after = try await waitForTerrain(coordinator)
        XCTAssertEqual(after.readCount, before.readCount)
        XCTAssertEqual(after.products.meshBuilds, before.products.meshBuilds)
        XCTAssertEqual(try fixture.sourceBytes(), sourceBytes)
        let finalHistory = await document.history()
        let finalRevision = await document.revision
        XCTAssertEqual(finalRevision, revision)
        XCTAssertEqual(finalHistory, history)
        XCTAssertTrue(original.statusModel.isDirty)
        XCTAssertEqual(original.statusModel.history, history)
        try fixture.restoreSource()
        let unchanged = try await document.readSelection(fixture.selection)
        XCTAssertEqual(unchanged.state(.zero)?.name, "minecraft:chest")
        XCTAssertEqual(unchanged.state(point)?.name, "minecraft:stone")
        let stillPending = try await document.readSelection(BlockSelection(pending, pending))
        XCTAssertEqual(stillPending.state(.zero)?.name, "minecraft:gold_block")
        child.showWorld()
        XCTAssertNil(session.workshop.activeEditor)
        XCTAssertTrue(session.workshop.editor === child)
        XCTAssertEqual(session.cameraPresentation, camera.value)
        XCTAssertTrue(original.statusModel.isDirty)
        XCTAssertEqual(original.statusModel.history, history)
        XCTAssertEqual(try fixture.sourceBytes(), sourceBytes)
        await session.shutdown()
    }

    private func verifyTypedData(_ value: BlockClipboard) throws {
        let object = try XCTUnwrap(value.objects.first)
        XCTAssertEqual(object.position, .zero)
        XCTAssertEqual(object.data["x"], .int(0))
        XCTAssertEqual(object.data["y"], .int(0))
        XCTAssertEqual(object.data["z"], .int(0))
        XCTAssertEqual(object.data["test:container"], SaveWorldFixture.typed)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, value.entities ?? [])).first)
        XCTAssertEqual(entity.position, SIMD3(0.5, 1, 0.5))
        XCTAssertEqual(entity.data["test:entity"], SaveWorldFixture.typed)
    }
}

@MainActor private final class NegativeIsolationFixture {
    let root: URL
    let world: URL
    let session: DocumentSession
    let lower = BlockPosition(x: -198, y: -3, z: -168)
    var selection: BlockSelection { BlockSelection(lower, lower + BlockPosition(x: 1, y: 1, z: 1)) }
    private var hidden = false
    private var actualWorld: URL { hidden ? root.appendingPathComponent("unavailable") : world }

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("structura-isolate-" + UUID().uuidString)
        world = root.appendingPathComponent("world")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", root.appendingPathComponent("logs").path]))
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let chest = BlockState(name: "minecraft:chest", properties: [:])
        var indices = [UInt16](repeating: 0, count: 4096)
        for y in 0..<2 {
            for z in 0..<2 {
                for x in 0..<2 {
                    indices[(lower + BlockPosition(x: x, y: y, z: z)).index] = 1
                }
            }
        }
        indices[lower.index] = 2
        let section = SectionPage(y: lower.section, palette: [.air, stone, chest], indices: indices)
        let object: NBT = .compound([
            "id": .string("minecraft:chest"), "x": .int(Int32(lower.x)), "y": .int(Int32(lower.y)), "z": .int(Int32(lower.z)),
            "Items": .list(type: 10, []), "test:container": SaveWorldFixture.typed,
        ])
        let column: NBT = .compound([
            "DataVersion": .int(3955), "Status": .string("minecraft:full"), "xPos": .int(Int32(lower.column.x)), "zPos": .int(Int32(lower.column.z)),
            "isLightOn": .byte(1), "block_entities": .list(type: 10, [object]),
            "sections": .list(
                type: 10,
                [
                    .compound([
                        "Y": .byte(Int8(lower.section)), "block_states": AnvilWriter.blockStates(section),
                        "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                        "SkyLight": .bytes(Data(repeating: 255, count: 2048)), "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                    ])
                ]),
        ])
        try AnvilWriter.write([lower.column: try NBTWriter.encode(column)], to: world.appendingPathComponent("region"))
        let entity: NBT = .compound([
            "id": .string("minecraft:pig"), "UUID": .ints([1, 2, 3, 4]),
            "Pos": .list(type: 6, [.double(Double(lower.x) + 0.5), .double(Double(lower.y) + 1), .double(Double(lower.z) + 0.5)]),
            "test:entity": SaveWorldFixture.typed,
        ])
        let entities: NBT = .compound([
            "DataVersion": .int(3955), "Position": .ints([Int32(lower.column.x), Int32(lower.column.z)]), "Entities": .list(type: 10, [entity]),
        ])
        try AnvilWriter.write([lower.column: try NBTWriter.encode(entities)], to: world.appendingPathComponent("entities"))
        let level: NBT = .compound([
            "Data": .compound([
                "DataVersion": .int(3955), "LevelName": .string("Independent Isolate"), "DayTime": .long(6000),
                "SpawnX": .int(Int32(lower.x)), "SpawnY": .int(Int32(lower.y + 6)), "SpawnZ": .int(Int32(lower.z)),
            ])
        ])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
    }

    func sourceBytes() throws -> [String: Data] {
        var result: [String: Data] = ["level.dat": try Data(contentsOf: actualWorld.appendingPathComponent("level.dat"))]
        for folder in ["region", "entities"] {
            for file in try FileManager.default.contentsOfDirectory(at: actualWorld.appendingPathComponent(folder), includingPropertiesForKeys: nil)
            where file.pathExtension == "mca" {
                result[folder + "/" + file.lastPathComponent] = try Data(contentsOf: file)
            }
        }
        return result
    }

    func hideSource() throws {
        try FileManager.default.moveItem(at: world, to: root.appendingPathComponent("unavailable"))
        hidden = true
    }

    func restoreSource() throws {
        guard hidden else { return }
        try FileManager.default.moveItem(at: actualWorld, to: world)
        hidden = false
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}
