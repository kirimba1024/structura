import XCTest
import CryptoKit
@testable import Structura

final class DocumentTests: XCTestCase {
    private let stone = BlockState(name: "minecraft:stone",properties: [:])
    private let glass = BlockState(name: "minecraft:glass",properties: [:])
    private let address = ColumnAddress(x: 0,z: 0)

    private static func makeDocument(_ world: URL,directory: URL? = nil,read: WorldDocument.Reader? = nil) async throws -> WorldDocument {
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: directory ?? world.appendingPathComponent("draft")),
                                     read: read ?? { try await store.documentSource($0) })
        try await document.restore()
        return document
    }

    func testFillUndoRedoRecoveryAndUntouchedSource() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let region = world.appendingPathComponent("region/r.0.0.mca"), bytes = try Data(contentsOf: region)
        let document = try await Self.makeDocument(world)
        let selection = BlockSelection(BlockPosition(x: 4,y: 14,z: 4),BlockPosition(x: 11,y: 18,z: 11))
        let change = try await document.fill(selection,with: glass,id: UUID())
        XCTAssertEqual(change.changedBlocks,320)
        XCTAssertEqual(change.affected,Set([address]+address.neighbors))
        let filled = try await document.column(address)
        XCTAssertEqual(filled?.sections[0]?.state(4,14,4),glass)
        XCTAssertEqual(filled?.sections[1]?.state(4,2,4),glass)
        XCTAssertEqual(filled?.sections[0]?.state(3,14,4),stone)
        _ = try await document.undo(id: UUID())
        let undone = try await document.column(address), originalView = await document.snapshot()
        XCTAssertEqual(undone?.sections[0]?.state(4,14,4),stone)
        XCTAssertNil(undone?.sections[1]); XCTAssertTrue(originalView.pages.isEmpty)
        let reopened = try await Self.makeDocument(world)
        let status = await reopened.status()
        XCTAssertTrue(status.canRedo); XCTAssertFalse(status.canUndo)
        _ = try await reopened.redo(id: UUID())
        let restored = try await reopened.column(address)
        XCTAssertEqual(restored?.sections[1]?.state(11,2,11),glass)
        XCTAssertEqual(try Data(contentsOf: region),bytes)
    }

    func testAbsentColumnRejectsEntireEdit() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await Self.makeDocument(world)
        let selection = BlockSelection(BlockPosition(x: 14,y: 1,z: 1),BlockPosition(x: 17,y: 2,z: 2))
        do { _ = try await document.fill(selection,with: glass,id: UUID()); XCTFail("Unknown treated as air") }
        catch { XCTAssertTrue(error.localizedDescription.contains("unavailable")) }
        let view = await document.snapshot(), status = await document.status()
        XCTAssertEqual(view.revision,0); XCTAssertTrue(view.pages.isEmpty); XCTAssertFalse(status.canUndo)
    }

    func testCancelledReadCannotCommitOrBecomeRedo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let entered = expectation(description: "Read started"), gate = DocumentReadGate(), store = WorldStore(world: world)
        let document = try await Self.makeDocument(world,read: { address in
            entered.fulfill(); await gate.wait()
            return try await store.documentSource(address)
        })
        let id = UUID(), selection = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 2,y: 2,z: 2))
        let material = glass
        let action = Task { try await document.fill(selection,with: material,id: id) }
        await fulfillment(of: [entered],timeout: 5)
        let cancelled = await document.cancel(id)
        XCTAssertTrue(cancelled)
        await gate.open()
        do { _ = try await action.value; XCTFail("Cancelled edit committed") } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        let status = await document.status()
        XCTAssertFalse(status.canUndo); XCTAssertFalse(status.canRedo); XCTAssertFalse(status.busy)
    }

    func testDraftWriteFailureKeepsPreviousRevision() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let blocked = world.appendingPathComponent("not-a-directory")
        let document = try await Self.makeDocument(world,directory: blocked)
        try Data([1]).write(to: blocked)
        let selection = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 2,y: 2,z: 2))
        do { _ = try await document.fill(selection,with: glass,id: UUID()); XCTFail("Unstored edit accepted") } catch {}
        let view = await document.snapshot(), status = await document.status()
        XCTAssertTrue(view.pages.isEmpty); XCTAssertFalse(status.canUndo); XCTAssertFalse(status.busy)
    }

    func testChangedWorldDoesNotReplayOldDraft() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await Self.makeDocument(world)
        _ = try await document.fill(BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 1,y: 1,z: 1)),with: glass,id: UUID())
        let file = DocumentDraft(world: world,directory: world.appendingPathComponent("draft")).file
        let before = try Data(contentsOf: file)
        let base = try XCTUnwrap(AnvilReader(world: world).read(address))
        let reopened = try await Self.makeDocument(world,read: { _ in DocumentSource(column: base,digest: Data([0])) })
        let view = await reopened.snapshot(),status = await reopened.status(),notice = await reopened.restoreNotice
        XCTAssertTrue(view.pages.isEmpty); XCTAssertFalse(status.canUndo)
        XCTAssertTrue(notice?.contains("changed outside") == true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let preserved = try FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent().appendingPathComponent("Preserved"),includingPropertiesForKeys: nil)
        XCTAssertEqual(preserved.count,1); XCTAssertEqual(try Data(contentsOf: preserved[0]),before)
    }

    func testPageFillNegativeCoordinatesAndBlockEntityUndo() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let position = BlockPosition(x: -1,y: -1,z: -1), chest = BlockState(name: "minecraft:chest",properties: ["facing":"north","type":"single","waterlogged":"false"])
        let page = SectionPage(y: -1,palette: [stone,chest],indices: (0..<4096).map { $0 == 4095 ? 1 : 0 })
        let entity = BlockEntity(position: position,data: .compound(["id":.string("minecraft:chest"),"LootTable":.string("example:keep")]))
        let base = ChunkColumn(address: position.column,dataVersion: 3955,sections: [-1:page],sourceBytes: 0,fingerprint: 1,blockEntities: [entity])
        let document = try await Self.makeDocument(world,read: { address in address == base.address ? DocumentSource(column: base,digest: Data([1])) : nil })
        let selection = BlockSelection(position,position)
        let erased = try await document.fill(selection,with: BlockState.air,id: UUID())
        XCTAssertEqual(erased.changedBlocks,1)
        let after = try await document.column(position.column)
        XCTAssertEqual(after?.blockEntities.count,0)
        XCTAssertEqual(after?.sections[-1]?.state(15,15,15),BlockState.air)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(position.column)
        XCTAssertEqual(restored?.blockEntities.count,1)
        XCTAssertEqual(restored?.blockEntities.first?.data["LootTable"]?.text,"example:keep")
    }

    func testNewEditDropsOnlyRedoAndNoOpKeepsHistory() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await Self.makeDocument(world), p = BlockPosition(x: 1,y: 1,z: 1), selection = BlockSelection(p,p)
        _ = try await document.fill(selection,with: glass,id: UUID())
        _ = try await document.undo(id: UUID())
        let noop = try await document.fill(selection,with: stone,id: UUID()), redo = await document.status()
        XCTAssertEqual(noop.changedBlocks,0); XCTAssertTrue(redo.canRedo)
        _ = try await document.fill(selection,with: BlockState.air,id: UUID())
        let branched = await document.status()
        XCTAssertFalse(branched.canRedo); XCTAssertTrue(branched.canUndo)
        _ = try await document.undo(id: UUID())
        let column = try await document.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),stone)
    }

    func testDraftChangesInvalidateOnlyTheirMeshNeighborhoodAndUndoReusesBase() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world), cache = TerrainCache(directory: world.appendingPathComponent("cache"))
        let document = try await Self.makeDocument(world,read: { try await store.documentSource($0) })
        let materials = MaterialLibrary(textures: [],layers: ["stone":1,"glass":2])
        let products = TerrainProducts(world: world,materials: materials,cache: cache,store: store)
        let original = try await products.prepare(address,using: await document.snapshot())
        _ = try await document.fill(BlockSelection(BlockPosition(x: 0,y: 15,z: 0),BlockPosition(x: 3,y: 17,z: 3)),with: glass,id: UUID())
        let view = await document.snapshot(), key = Data([1,2,3])
        XCTAssertNotEqual(view.key(key,at: address),key)
        XCTAssertNotEqual(view.key(key,at: address.neighbors[0]),key)
        XCTAssertEqual(view.key(key,at: address.offset(2,0)),key)
        let edited = try await products.prepare(address,using: await document.snapshot())
        XCTAssertFalse(try XCTUnwrap(edited).reused)
        XCTAssertGreaterThan(edited?.packet.translucent.count ?? 0,0)
        XCTAssertEqual(original?.packet.translucent.count,0)
        _ = try await document.undo(id: UUID())
        let reused = try await products.prepare(address,using: await document.snapshot())
        XCTAssertTrue(try XCTUnwrap(reused).reused)
        XCTAssertEqual(reused?.packet.opaque.count,original?.packet.opaque.count)
        await products.finish()
    }

    func testRayPickUsesExactDataAndStopsAtUnknown() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let ray = BlockRay(origin: SIMD3(8.5,25,8.5),direction: SIMD3(0,-1,0))
        let hit = try await ray.pick { try await store.read($0) }
        XCTAssertEqual(hit,BlockPosition(x: 8,y: 15,z: 8))
        do {
            _ = try await BlockRay(origin: SIMD3(-0.5,25,8.5),direction: SIMD3(1,-1,0)).pick { try await store.read($0) }
            XCTFail("Ray crossed unknown space")
        } catch { XCTAssertTrue(error.localizedDescription.contains("unavailable")) }
    }
}

private actor DocumentReadGate {
    private var continuation: CheckedContinuation<Void,Never>?
    func wait() async { await withCheckedContinuation { continuation = $0 } }
    func open() { continuation?.resume(); continuation = nil }
}

extension DocumentTests {
    @MainActor func testEditingRoutePreservesSelectionAndHistory() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await Self.makeDocument(world)
        let editing = EditingSession(document: document) { _ in }
        let checks = try await EditingSmoke.run(editing,address: address)
        XCTAssertTrue(checks.values.allSatisfy { $0 })
        XCTAssertTrue(editing.statusModel.canUndo)
        XCTAssertEqual(editing.selection?.volume,192)
        let recovered = try await Self.makeDocument(world)
        let state = await recovered.status()
        XCTAssertTrue(state.canUndo)
        XCTAssertGreaterThan(state.editedPages,0)
    }
}

extension DocumentTests {
    func testSecondWindowCannotOverwriteAnAcceptedDraft() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let first = try await Self.makeDocument(world), second = try await Self.makeDocument(world)
        let p = BlockPosition(x: 1,y: 1,z: 1), selection = BlockSelection(p,p)
        _ = try await first.fill(selection,with: glass,id: UUID())
        do { _ = try await second.fill(selection,with: BlockState.air,id: UUID()); XCTFail("Stale window replaced the draft") }
        catch { XCTAssertTrue(error.localizedDescription.contains("Another window changed")) }
        let unchanged = await second.snapshot()
        XCTAssertTrue(unchanged.pages.isEmpty)
        let recovered = try await Self.makeDocument(world), column = try await recovered.column(address)
        XCTAssertEqual(column?.sections[0]?.state(1,1,1),glass)
    }
}

extension DocumentTests {
    func testUnreadableDraftIsKeptAsideAndTheWorldStillOpens() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let document = try await Self.makeDocument(world)
        let p = BlockPosition(x: 1,y: 1,z: 1)
        _ = try await document.fill(BlockSelection(p,p),with: glass,id: UUID())
        let file = DocumentDraft(world: world,directory: world.appendingPathComponent("draft")).file
        for damaged in [Data("{\"format\":1,".utf8),try Data(contentsOf: file).replacingOccurrences(of: "\"cursor\":1",with: "\"cursor\":9")] {
            try damaged.write(to: file)
            let reopened = try await Self.makeDocument(world)
            let notice = await reopened.restoreNotice,status = await reopened.status(),column = try await reopened.column(address)
            XCTAssertTrue(notice?.contains("could not be restored") == true,notice ?? "no notice")
            XCTAssertFalse(status.canUndo); XCTAssertEqual(column?.sections[0]?.state(1,1,1),stone)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
            _ = try await reopened.fill(BlockSelection(p,p),with: glass,id: UUID())
        }
        let preserved = try FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent().appendingPathComponent("Preserved"),includingPropertiesForKeys: nil)
        XCTAssertEqual(preserved.count,2)
    }
}

private extension Data {
    func replacingOccurrences(of target: String,with replacement: String) -> Data {
        Data(String(decoding: self,as: UTF8.self).replacingOccurrences(of: target,with: replacement).utf8)
    }
}
