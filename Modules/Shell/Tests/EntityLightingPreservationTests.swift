import Assets
import Document
import Formats
import Foundation
import MapsCore
import Meshing
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

final class EntityLightingPreservationTests: XCTestCase {
    func testEndermanRotationAfterMapPromotionKeepsTerrainLightThroughPreviewApplyUndoRedoAndSave() async throws {
        let fixture = try EndermanLightingFixture()
        defer { fixture.remove() }
        let materials = try TestResources.java1211Materials()
        let reference = TerrainProducts(world: fixture.world, materials: materials)
        var expected: [ColumnAddress: TerrainPacket] = [:]
        for address in fixture.targets {
            let result = try await reference.prepare(address)
            expected[address] = try XCTUnwrap(result).packet
        }
        await reference.finish()
        let store = WorldStore(world: fixture.world)
        let history = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: history, view: DocumentView())
        for address in fixture.columns.keys.sorted() {
            let receipt = try await store.source(address)
            let source = try XCTUnwrap(receipt)
            await store.acceptCartographyVolume(MapColumnVolume(fixture.columns[address]!), terrain: source.digest)
        }
        let promoted = await store.cachedColumns(fixture.targets)
        let reads = await store.statistics()
        XCTAssertEqual(reads.decodes, 0)
        for address in fixture.targets { XCTAssertEqual(promoted[address]?.light, fixture.columns[address]?.light) }
        let retained = await store.cartographyVolumeStatistics()
        XCTAssertLessThanOrEqual(retained.bytes, 128 << 20)
        let document = WorldDocument(
            world: fixture.world, persistence: DocumentPersistence.world(fixture.world),
            sourcesChanged: { backing, affected in
                await store.refresh(backing, affected: affected)
            }
        ) { try await store.documentSource($0) }
        let products = TerrainProducts(world: fixture.world, materials: materials, store: store)
        let initialStatus = await document.status()
        XCTAssertFalse(initialStatus.isDirty)
        try await fixture.verify(document, products: products, expected: expected)
        for address in fixture.targets {
            let column = try await document.column(address)
            let source = try XCTUnwrap(column?.entities.first)
            XCTAssertEqual(source.id, "minecraft:enderman")
            let rotated = try XCTUnwrap(WorldEntity.read(.list(type: 10, [EntityTransform.rotation(source.data, yaw: 45, pitch: 0)])).first)
            let plan = EntityTransformPlan(before: source, after: rotated, label: "Rotate Enderman")
            let before = await document.snapshot()
            let prepared = try await document.prepareEdit(plan.edits(), label: plan.label, context: Set(fixture.columns.keys))
            let preview = try EntityPreview.build(before: source, after: rotated, materials: materials)
            XCTAssertFalse(preview.geometry.vertices.isEmpty)
            XCTAssertTrue(preview.geometry.replacedBlocks.isEmpty)
            for point in fixture.columns.keys {
                XCTAssertEqual(prepared.before[point]?.sections, prepared.after[point]?.sections)
                XCTAssertEqual(prepared.before[point]?.light, prepared.after[point]?.light)
                XCTAssertEqual(prepared.before[point]?.motionBlocking, prepared.after[point]?.motionBlocking)
            }
            let pending = await document.snapshot()
            XCTAssertEqual(pending.revision, before.revision)
            try fixture.verifyUnwritten()
            let applied = try await document.apply(prepared.edit, id: UUID())
            XCTAssertNotNil(applied)
            try await fixture.verify(document, products: products, expected: expected)
            let changed = try await products.prepare(address, using: XCTUnwrap(applied).view)
            XCTAssertNotEqual(changed?.packet.entityRanges.map(\.key), expected[address]?.entityRanges.map(\.key))
        }
        let appliedHistory = await document.history()
        XCTAssertEqual(appliedHistory.entries.count, 2)
        for _ in fixture.targets {
            _ = try await document.undo(id: UUID())
            try await fixture.verify(document, products: products, expected: expected)
        }
        for address in fixture.targets {
            let column = try await document.column(address)
            XCTAssertEqual(column?.entities.first?.yaw, 0)
        }
        for _ in fixture.targets {
            _ = try await document.redo(id: UUID())
            try await fixture.verify(document, products: products, expected: expected)
        }
        try fixture.verifyUnwritten()
        _ = try await document.save()
        let savedStatus = await document.status()
        XCTAssertFalse(savedStatus.isDirty)
        try fixture.verifyTerrainFiles()
        let reopened = WorldStore(world: fixture.world)
        let reopenedProducts = TerrainProducts(world: fixture.world, materials: materials, store: reopened)
        let reopenedDocument = WorldDocument(world: fixture.world) { try await reopened.documentSource($0) }
        try await fixture.verify(reopenedDocument, products: reopenedProducts, expected: expected)
        for address in fixture.targets {
            let column = try await reopenedDocument.column(address)
            XCTAssertEqual(column?.entities.first?.yaw, 45)
        }
        await reopenedProducts.finish()
        await products.finish()
        await history.stop()
    }
}

private struct EndermanLightingFixture {
    let world: URL
    let targets = [ColumnAddress(x: 0, z: 0), ColumnAddress(x: 1, z: 0)]
    let columns: [ColumnAddress: ChunkColumn]
    let terrainFiles: [URL: Data]
    let entityFile: URL
    let entityBytes: Data

    init() throws {
        world = try makeTestWorld(block: "minecraft:end_stone")
        var roots: [ColumnAddress: Data] = [:]
        var entities: [ColumnAddress: Data] = [:]
        var heights = [UInt64](repeating: 0, count: 37)
        for index in 0..<256 { heights[index / 7] |= 16 << (index % 7 * 9) }
        for z in -1...1 {
            for x in -1...2 {
                let address = ColumnAddress(x: x, z: z)
                let root: NBT = .compound([
                    "DataVersion": .int(3955), "xPos": .int(Int32(x)), "zPos": .int(Int32(z)), "yPos": .int(0),
                    "Status": .string("minecraft:full"), "isLightOn": .byte(1), "Heightmaps": .compound(["MOTION_BLOCKING": .longs(heights)]),
                    "sections": .list(
                        type: 10,
                        [
                            .compound([
                                "Y": .byte(0), "block_states": .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:end_stone")])])]),
                                "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                            ]),
                            .compound(["Y": .byte(1)]), .compound(["Y": .byte(2)]),
                        ]),
                ])
                roots[address] = try NBTWriter.encode(root)
                if (0...1).contains(x), z == 0 {
                    let entity: NBT = .compound([
                        "id": .string("minecraft:enderman"), "UUID": .ints([0, 0, 0, Int32(x + 1)]),
                        "Pos": .list(type: 6, [.double(Double(x * 16) + 8.5), .double(16), .double(8.5)]),
                        "Rotation": .list(type: 5, [.float(0), .float(0)]), "Health": .float(40),
                    ])
                    entities[address] = try NBTWriter.encode(
                        .compound(["DataVersion": .int(3955), "Position": .ints([Int32(x), Int32(z)]), "Entities": .list(type: 10, [entity])]))
                }
            }
        }
        try AnvilWriter.write(roots, to: world.appendingPathComponent("region"))
        try AnvilWriter.write(entities, to: world.appendingPathComponent("entities"))
        let reader = AnvilReader(world: world)
        var loaded: [ColumnAddress: ChunkColumn] = [:]
        for address in roots.keys { loaded[address] = try XCTUnwrap(reader.read(address)) }
        columns = loaded
        let directory = world.appendingPathComponent("region")
        terrainFiles = try Dictionary(
            uniqueKeysWithValues: FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil).map { ($0, try Data(contentsOf: $0)) }
        )
        entityFile = world.appendingPathComponent("entities/r.0.0.mca")
        entityBytes = try Data(contentsOf: entityFile)
    }

    func verify(
        _ document: WorldDocument, products: TerrainProducts, expected: [ColumnAddress: TerrainPacket], file: StaticString = #filePath, line: UInt = #line
    ) async throws {
        let view = await document.snapshot()
        XCTAssertTrue(view.pages.isEmpty, file: file, line: line)
        for (address, original) in columns {
            let column = try await document.column(address)
            XCTAssertEqual(column?.light, original.light, file: file, line: line)
            XCTAssertEqual(column?.sections, original.sections, file: file, line: line)
            XCTAssertEqual(column?.motionBlocking, original.motionBlocking, file: file, line: line)
            for y in [8, 15, 16, 31, 32] { XCTAssertEqual(column?.savedLight(x: 8, y: y, z: 8), 0, file: file, line: line) }
        }
        for address in targets {
            let result = try await products.prepare(address, using: view)
            let packet = try XCTUnwrap(result, file: file, line: line).packet
            let baseline = try XCTUnwrap(expected[address])
            XCTAssertFalse(packet.missingSavedLight, file: file, line: line)
            XCTAssertFalse(packet.opaque.isEmpty, file: file, line: line)
            XCTAssertTrue(packet.opaque.allSatisfy { $0.savedLight == 0 }, file: file, line: line)
            XCTAssertEqual(words(packet.opaque), words(baseline.opaque), file: file, line: line)
            XCTAssertEqual(words(packet.translucent), words(baseline.translucent), file: file, line: line)
        }
    }

    func words(_ quads: [TerrainQuad]) -> [[UInt32]] { quads.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] } }
    func verifyTerrainFiles() throws { for (file, data) in terrainFiles { XCTAssertEqual(try Data(contentsOf: file), data) } }
    func verifyUnwritten() throws {
        try verifyTerrainFiles()
        XCTAssertEqual(try Data(contentsOf: entityFile), entityBytes)
    }
    func remove() { try? FileManager.default.removeItem(at: world) }
}
