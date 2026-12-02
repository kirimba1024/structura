import Document
import Editing
import Formats
import Meshing
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityCollisionMoveTests: XCTestCase {
    private let start = SIMD3<Double>(3.5, 1, 2.5)
    private let originalColumn = ColumnAddress(x: 0, z: 0)
    private let nextColumn = ColumnAddress(x: 1, z: 0)

    func testGrabKeepsTheZombiesDepthInFrontOfAWallInBothApplyModes() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:zombie")
        defer { fixture.remove() }
        let structure = fixture.value
        var indices = structure.indices
        let width = structure.size.x
        let layer = width * structure.size.z
        for y in 1...4 {
            let row = y * layer + 6 * width
            for x in 1...4 { indices[row + x] = 1 }
        }
        let withWall = BlockClipboard(
            dataVersion: structure.dataVersion, size: structure.size, palette: structure.palette, indices: indices, objects: structure.objects,
            entities: structure.entities)
        try StructureFormat.write(withWall, to: fixture.file)
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: try TestResources.java1211Materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let column = try await editing.document.column(originalColumn)
        let source = try XCTUnwrap(column?.entities.min { $0.position.x < $1.position.x })
        let drag = session.entityDrag

        func ray(offset: Double = 0) -> BlockRay {
            BlockRay(origin: SIMD3(source.position.x + offset, 2.25, 0.5), direction: SIMD3(0, 0, 1))
        }

        let behind = try await editing.placement.entitySupport(ray(), dataVersion: editing.worldDataVersion)
        XCTAssertEqual(behind?.point.z, 6)
        for immediately in [false, true] {
            editing.setApplyImmediately(immediately)
            drag.begin(ray(), editing: editing, session: session)
            drag.move(ray())
            await drag.waitUntilIdle()
            XCTAssertEqual(editing.sceneEntity?.position, source.position)
            XCTAssertNil(editing.preview)

            drag.move(ray(offset: 0.125))
            await drag.waitUntilIdle()
            let visible = try XCTUnwrap(editing.sceneEntity)
            XCTAssertEqual(visible.position, source.position + SIMD3(0.125, 0, 0))
            let movingHistory = await editing.document.history()
            XCTAssertTrue(movingHistory.entries.isEmpty)

            drag.release(ray(offset: 0.25))
            await drag.waitUntilIdle()
            await editing.previewWork.wait()
            await editing.waitForAction()
            let destination = source.position + SIMD3(0.25, 0, 0)
            let accepted = await editing.document.history()
            XCTAssertEqual(editing.sceneEntity?.position, destination)
            XCTAssertEqual(accepted.entries.count, immediately ? 1 : 0)
            if immediately {
                XCTAssertNil(editing.preview)
            } else {
                XCTAssertTrue(editing.canApplyPreview)
                XCTAssertTrue(session.cancelGhost())
                XCTAssertEqual(editing.sceneEntity?.position, source.position)
            }
        }
        await session.shutdown()
    }

    func testDragKeepsReadyGeometryAndExactSupportThroughCancelApplyHistoryAndReopen() async throws {
        let fixture = try EntityMoveWorldFixture()
        defer { fixture.remove() }
        let original = try installSheepAndSupports(in: fixture.world)
        let editing = try await fixture.open()
        let drag = fixture.session.entityDrag
        let document = editing.document
        editing.setApplyImmediately(false)
        drag.begin(fixture.ray(start.x), editing: editing, session: fixture.session)
        var previewIdentity: ObjectIdentifier?
        for (x, y) in [(8.375, 1.0), (10.5, 1.0), (12.625, 1.0), (14.375, 2.0), (15.75, 1.5), (16.25, 1.0625), (18.5, 2.0)] {
            drag.move(fixture.ray(x))
            await drag.waitUntilIdle()
            let pose = try XCTUnwrap(fixture.session.entityTransform.candidate?.position, editing.statusModel.message)
            XCTAssertEqual(pose, SIMD3(x, y, start.z))
            let identity = try XCTUnwrap(editing.presentedPreview?.render?.identity, editing.previewDetail)
            if let previewIdentity { XCTAssertEqual(identity, previewIdentity) } else { previewIdentity = identity }
        }
        drag.release(fixture.ray(18.5))
        await drag.waitUntilIdle()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.displayedEntity?.position, SIMD3(18.5, 2, start.z))
        let before = await document.history()
        XCTAssertTrue(before.entries.isEmpty)
        XCTAssertTrue(fixture.session.cancelGhost())
        let cancelled = try await document.column(originalColumn)
        XCTAssertEqual(cancelled?.entities.first?.data, original)

        editing.setApplyImmediately(true)
        drag.begin(fixture.ray(start.x), editing: editing, session: fixture.session)
        drag.move(fixture.ray(16.25))
        await drag.waitUntilIdle()
        drag.release(fixture.ray(20.5))
        await drag.waitUntilIdle()
        await editing.previewWork.wait()
        await editing.waitForAction()
        let refused = await document.history()
        XCTAssertEqual(refused, before)
        XCTAssertTrue(editing.statusModel.actionError?.contains("powder_snow") == true)
        let carpet = SIMD3(16.25, 1.0625, start.z)
        XCTAssertEqual(editing.preview?.displayedEntity?.position, carpet)
        XCTAssertTrue(editing.canApplyPreview)
        editing.apply()
        await editing.waitForAction()
        let applied = await document.history()
        XCTAssertEqual(applied.recordedActions.count, 1)
        XCTAssertEqual(applied.cursor, 1)
        try await verify(document, at: carpet, original: original)

        editing.undo()
        await editing.waitForAction()
        let undone = await document.history()
        XCTAssertEqual(undone.recordedActions, applied.recordedActions)
        XCTAssertEqual(undone.cursor, 0)
        try await verify(document, at: start, original: original)
        editing.redo()
        await editing.waitForAction()
        let redone = await document.history()
        XCTAssertEqual(redone, applied)
        try await verify(document, at: carpet, original: original)

        try await editing.saveAccepted(refreshView: false)
        await fixture.session.shutdown()
        let store = WorldStore(world: fixture.world)
        let reopened = WorldDocument(world: fixture.world) { try await store.documentSource($0) }
        try await verify(reopened, at: carpet, original: original)
        let reader = AnvilReader(world: fixture.world)
        let source = try XCTUnwrap(reader.source(nextColumn, folder: "entities"))
        var entityNBT = NBTReader(try AnvilReader.payload(source))
        let persisted = try entityNBT.read()
        XCTAssertEqual(persisted["Entities"]?.items.first?["Pos"], position(carpet))
        XCTAssertEqual(try reader.read(nextColumn)?.sections[0]?.state(0, 1, 2).name, "minecraft:white_carpet")
    }

    func testEntityOnlyPreviewTracksNativeSupportAndImmediateClickUsesItsOwnRay() async throws {
        let fixture = try EntityMoveWorldFixture()
        defer { fixture.remove() }
        let original = try installSheepAndSupports(in: fixture.world)
        let editing = try await fixture.open()
        let initial = try await editing.document.column(originalColumn)
        editing.select(try XCTUnwrap(initial?.entities.first))
        await editing.waitForSelection()
        editing.setApplyImmediately(true)
        editing.copy(.move)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview?.placement?.isEntityOnly == true)
        editing.trackPlacement(fixture.ray(10.5))
        await editing.placement.waitForTracking()
        let grass = SIMD3(10.5, 1, start.z)
        XCTAssertEqual(editing.preview?.placement?.position, grass)
        editing.confirmPlacement(fixture.ray(20.5))
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        XCTAssertEqual(editing.preview?.placement?.position, grass)
        XCTAssertTrue(editing.statusModel.message.contains("powder_snow"))
        let before = await editing.document.history()
        XCTAssertTrue(before.entries.isEmpty)
        editing.confirmPlacement(fixture.ray(15.75))
        editing.trackPlacement(fixture.ray(16.25))
        await editing.placement.waitForTracking()
        await editing.waitForAction()
        XCTAssertNil(editing.preview)
        try await verify(editing.document, at: SIMD3(15.75, 1.5, start.z), original: original)
        let after = await editing.document.history()
        XCTAssertEqual(after.recordedActions.count, 1)
        await fixture.session.shutdown()
    }

    private func verify(_ document: WorldDocument, at expected: SIMD3<Double>, original: NBT) async throws {
        let west = try await document.column(originalColumn)
        let east = try await document.column(nextColumn)
        let current = try XCTUnwrap((expected.x < 16 ? west : east)?.entities.first)
        XCTAssertEqual(current.position, expected)
        XCTAssertEqual(current.data, try NBTPath("Pos").replacing(in: original, with: position(expected)))
        XCTAssertEqual((west?.entities.count ?? 0) + (east?.entities.count ?? 0), 1)
    }

    private func position(_ point: SIMD3<Double>) -> NBT { .list(type: 6, [.double(point.x), .double(point.y), .double(point.z)]) }

    private func installSheepAndSupports(in world: URL) throws -> NBT {
        let states: [(Int, Int, String)] = [
            (8, 1, "short_grass"), (10, 1, "tall_grass[half=lower]"), (10, 2, "tall_grass[half=upper]"), (12, 1, "dandelion"),
            (14, 1, "glass"), (15, 1, "stone_slab[type=bottom]"), (16, 1, "white_carpet"), (18, 1, "stone_slab[type=top]"), (20, 1, "powder_snow"),
        ]
        let palette = try [BlockState.air, BlockCatalog.resolve("dirt")] + states.map { try BlockCatalog.resolve($0.2) }
        var roots: [ColumnAddress: Data] = [:]
        for address in [originalColumn, nextColumn] {
            var indices = [UInt16](repeating: 0, count: 4096)
            for block in 0..<256 { indices[block] = 1 }
            for (index, (x, y, _)) in states.enumerated() where x >> 4 == address.x {
                indices[BlockPosition(x: x, y: y, z: 2).index] = UInt16(index + 2)
            }
            let section = SectionPage(y: 0, palette: palette, indices: indices)
            let root: NBT = .compound([
                "DataVersion": .int(3955), "xPos": .int(Int32(address.x)), "zPos": .int(0), "Status": .string("minecraft:full"),
                "sections": .list(type: 10, [.compound(["Y": .byte(0), "block_states": AnvilWriter.blockStates(section)])]),
            ])
            roots[address] = try NBTWriter.encode(root)
        }
        try AnvilWriter.write(roots, to: world.appendingPathComponent("region"))
        let sheep: NBT = .compound([
            "id": .string("minecraft:sheep"), "UUID": .ints([1, 2, 3, 4]), "Pos": position(start), "Color": .byte(7),
            "test:foreign": SaveWorldFixture.typed,
        ])
        let region: NBT = .compound([
            "DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [sheep]),
        ])
        try AnvilWriter.write([originalColumn: NBTWriter.encode(region)], to: world.appendingPathComponent("entities"))
        return sheep
    }
}
