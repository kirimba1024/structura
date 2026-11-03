import Assets
import Document
import Foundation
import Meshing
import Voxel
import WorldModel
import XCTest

final class DocumentLightingCacheTests: XCTestCase {
    func testFirstEditKeepsSavedLightAndTheOuterMeshCacheKey() async throws {
        let fixture = LightingFixture()
        let document = fixture.document()
        let change = try await fixture.edit(document, at: 8)
        fixture.verify(change, previous: DocumentView())
        XCTAssertEqual(fixture.geometry(fixture.outer, view: change.view), fixture.geometry(fixture.outer, view: DocumentView()))
        XCTAssertFalse(change.affected.contains(fixture.outer))
        XCTAssertEqual(change.view.key(fixture.key, at: fixture.outer), fixture.key)
        for column in fixture.columns.values { XCTAssertEqual(change.view.column(column).light, column.light) }
        let unrelated = ColumnAddress(x: 3, z: 0)
        XCTAssertFalse(change.affected.contains(unrelated))
        XCTAssertEqual(change.view.key(fixture.key, at: unrelated), fixture.key)
    }

    func testLaterEditReusesTheOuterMeshWhileItsLightAvailabilityStaysTheSame() async throws {
        let fixture = LightingFixture()
        let document = fixture.document()
        let first = try await fixture.edit(document, at: 8)
        let second = try await fixture.edit(document, at: 9)
        fixture.verify(second, previous: first.view)
        XCTAssertFalse(second.affected.contains(fixture.outer))
        XCTAssertEqual(second.view.key(fixture.key, at: fixture.outer), first.view.key(fixture.key, at: fixture.outer))
        XCTAssertEqual(fixture.geometry(fixture.outer, view: second.view), fixture.geometry(fixture.outer, view: first.view))
    }

    func testUndoAndRedoKeepOriginalLightAndTheOuterContentKey() async throws {
        let fixture = LightingFixture()
        let document = fixture.document()
        let applied = try await fixture.edit(document, at: 8)
        let undone = try await document.undo(id: UUID())
        fixture.verify(undone, previous: applied.view)
        XCTAssertFalse(undone.affected.contains(fixture.outer))
        XCTAssertEqual(undone.view.key(fixture.key, at: fixture.outer), fixture.key)
        XCTAssertEqual(fixture.geometry(fixture.outer, view: undone.view), fixture.geometry(fixture.outer, view: DocumentView()))
        let redone = try await document.redo(id: UUID())
        fixture.verify(redone, previous: undone.view)
        XCTAssertFalse(redone.affected.contains(fixture.outer))
        XCTAssertEqual(redone.view.key(fixture.key, at: fixture.outer), applied.view.key(fixture.key, at: fixture.outer))
        for column in fixture.columns.values {
            XCTAssertEqual(applied.view.column(column).light, column.light)
            XCTAssertEqual(undone.view.column(column).light, column.light)
            XCTAssertEqual(redone.view.column(column).light, column.light)
        }
    }

    func testEntityOnlyEditKeepsSavedLightAndTheOuterCacheKey() async throws {
        let fixture = LightingFixture()
        let document = fixture.document()
        let root = NBT.compound(["id": .string("minecraft:cow"), "UUID": .ints([1, 2, 3, 4]), "Pos": .list(type: 6, [.double(8), .double(8), .double(8)])])
        let edit = RegionEdit(
            selection: BlockSelection(.zero, .init(x: 15, y: 15, z: 15)), state: .air, changesBlocks: false,
            entityPatch: EntityPatch(before: [], after: [root], scoped: false))
        let change = try await document.edit([edit], label: "Entity", id: UUID())
        XCTAssertFalse(change.affected.contains(fixture.outer))
        XCTAssertEqual(change.view.key(fixture.key, at: fixture.outer), fixture.key)
        for (address, column) in fixture.columns { XCTAssertEqual(change.view.column(column).light, fixture.columns[address]?.light) }
    }
}

private struct LightingFixture {
    let columns: [ColumnAddress: ChunkColumn]
    let materials: MaterialLibrary
    let outer = ColumnAddress(x: 2, z: 0)
    let key = Data([7])

    init() {
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for z in -2...2 {
            for x in -2...2 {
                let address = ColumnAddress(x: x, z: z)
                var indices = [UInt16](repeating: 0, count: 4096)
                indices[(x == 0 && z == 0 ? 8 : 0) + 8 * 16 + 8 * 256] = 1
                let page = SectionPage(y: 0, palette: [.air, stone], indices: indices)
                let light = SavedLightSection(sky: Data(repeating: abs(x) == 2 || abs(z) == 2 ? 0 : 255, count: 2048), block: Data(repeating: 0, count: 2048))
                columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0, light: [0: light])
            }
        }
        self.columns = columns
        materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: Array(repeating: 255, count: 1024))], layers: ["stone": 0])
    }

    func document() -> WorldDocument {
        let columns = columns
        return WorldDocument(world: URL(fileURLWithPath: "/tmp/structura-lighting-dependencies-" + UUID().uuidString)) { address in
            columns[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
    }

    func edit(_ document: WorldDocument, at x: Int) async throws -> DocumentChange {
        let point = BlockPosition(x: x, y: 8, z: 8)
        return try await document.fill(BlockSelection(point, point), with: BlockState(name: "minecraft:dirt", properties: [:]), id: UUID())
    }

    func geometry(_ address: ColumnAddress, view: DocumentView) -> [[UInt32]] {
        let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { neighbor in columns[neighbor].map { (neighbor, view.column($0)) } })
        let packet = TerrainMesher.build(view.column(columns[address]!), neighbors: neighbors, materials: materials, merge: false)
        return packet.opaque.map { [$0.position, $0.surface, $0.tint, $0.shape, $0.light] }
    }

    func verify(_ change: DocumentChange, previous: DocumentView, file: StaticString = #filePath, line: UInt = #line) {
        for address in columns.keys where geometry(address, view: previous) != geometry(address, view: change.view) {
            XCTAssertTrue(change.affected.contains(address), "Changed mesh outside the invalidation at \(address)", file: file, line: line)
            XCTAssertNotEqual(previous.key(key, at: address), change.view.key(key, at: address), "Stale mesh key at \(address)", file: file, line: line)
        }
    }
}
