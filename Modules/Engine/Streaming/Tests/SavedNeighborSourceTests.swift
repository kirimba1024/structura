import Concurrency
import Document
import Formats
import Foundation
import Streaming
import Synchronization
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

final class SavedNeighborSourceTests: XCTestCase {
    func testDefaultContentContinuesWithNeighborPaintAndHistoryWithoutEvictingAnUnchangedTrackedColumn() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let content = DocumentContent(world: fixture.world, persistence: DocumentPersistence.world(fixture.world))
        let document = content.document
        _ = try await document.fill(BlockSelection(SaveWorldFixture.distant, SaveWorldFixture.distant), with: SaveWorldFixture.glass, id: UUID())
        _ = try await document.save()
        let neighbor = SaveWorldFixture.neighbor
        let previous = try await content.store.documentSource(neighbor)
        let original = try fixture.root(neighbor)
        _ = try await document.readSelection(BlockSelection(SaveWorldFixture.distant, SaveWorldFixture.distant))
        let retained = await content.store.entries[SaveWorldFixture.second]
        XCTAssertNotNil(retained?.terrain)
        _ = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        let saved = try await document.save()
        XCTAssertTrue(saved.affected.contains(neighbor))
        XCTAssertEqual(try fixture.root(neighbor), try fixture.relitNeighbor(original))
        let expected = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(neighbor))
        let current = try await content.store.documentSource(neighbor)
        XCTAssertNotEqual(previous?.digest, expected.digest)
        XCTAssertEqual(current?.digest, expected.digest)
        let kept = await content.store.entries[SaveWorldFixture.second]
        XCTAssertEqual(kept?.terrain?.fingerprint, retained?.terrain?.fingerprint)
        XCTAssertEqual(kept?.touched, retained?.touched)
        let point = BlockPosition(x: 17, y: 1, z: 1)
        let proposal = EditProposal.edit(RegionEdit(selection: BlockSelection(point, point), state: SaveWorldFixture.glass), label: "Paint", brush: true)
        _ = try await document.edit(proposal.validatedEdits(), label: proposal.label, id: UUID())
        try await assertSaved(document, in: fixture.world, at: point, state: SaveWorldFixture.glass)
        _ = try await document.undo(id: UUID())
        try await assertSaved(document, in: fixture.world, at: point, state: BlockState(name: "minecraft:stone", properties: [:]))
        _ = try await document.redo(id: UUID())
        try await assertSaved(document, in: fixture.world, at: point, state: SaveWorldFixture.glass)
    }

    func testLocalLightingOfTheOriginalColumnCanContinueAfterSave() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let content = DocumentContent(world: fixture.world, persistence: DocumentPersistence.world(fixture.world))
        _ = try await content.document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await content.document.save()
        let point = BlockPosition(x: 3, y: 1, z: 1)
        _ = try await content.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        try await assertSaved(content.document, in: fixture.world, at: point, state: SaveWorldFixture.glass)
    }

    func testTheSameSaveSequenceAlsoWorksWithoutARetainedCache() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let store = WorldStore(world: fixture.world, byteLimit: 0)
        let document = document(fixture, store: store)
        for point in [SaveWorldFixture.point, BlockPosition(x: 17, y: 1, z: 1), BlockPosition(x: 3, y: 1, z: 1)] {
            _ = try await document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
            try await assertSaved(document, in: fixture.world, at: point, state: SaveWorldFixture.glass)
        }
    }

    func testPartialInstallationRefreshesTheWrittenNeighborBeforeTheNextEditAndRetry() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let content = DocumentContent(world: fixture.world, persistence: NeighborReceiptFaultBacking(backing: .world(fixture.world)))
        let previous = try await content.store.documentSource(SaveWorldFixture.neighbor)
        _ = try await content.document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        do {
            _ = try await content.document.save()
            XCTFail("The installed region must report the injected failure")
        } catch { XCTAssertTrue(error is SaveInstallationFailure, error.localizedDescription) }
        let partial = await content.document.status()
        XCTAssertTrue(partial.isDirty)
        XCTAssertTrue(partial.canUndo)
        let expected = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(SaveWorldFixture.neighbor))
        let current = try await content.store.documentSource(SaveWorldFixture.neighbor)
        XCTAssertNotEqual(previous?.digest, expected.digest)
        XCTAssertEqual(current?.digest, expected.digest)
        let point = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await content.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        try await assertSaved(content.document, in: fixture.world, at: point, state: SaveWorldFixture.glass)
    }

    func testAFluidTickAloneRefreshesTheNeighborSource() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let neighbor = SaveWorldFixture.neighbor
        var fields = try SaveWorldFixture.fields(fixture.relitNeighbor(fixture.root(neighbor)))
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[BlockPosition(x: 18, y: 1, z: 2).index] = 1
        indices[BlockPosition(x: 16, y: 1, z: 1).index] = 2
        let page = SectionPage(
            y: 0,
            palette: [
                BlockState(name: "minecraft:stone", properties: [:]), BlockState(name: "minecraft:chest", properties: [:]),
                .init(name: "minecraft:water", properties: ["level": "0"]),
            ],
            indices: indices)
        fields["sections"] = .list(
            type: 10,
            try XCTUnwrap(fields["sections"]?.items).map { value in
                var section = try SaveWorldFixture.fields(value)
                if section["Y"]?.integer == 0 { section["block_states"] = AnvilWriter.blockStates(page) }
                return .compound(section)
            })
        fields["fluid_ticks"] = .list(type: 10, [])
        try AnvilWriter.write([neighbor: NBTWriter.encode(.compound(fields))], to: fixture.world.appendingPathComponent("region"))
        let content = DocumentContent(world: fixture.world, persistence: DocumentPersistence.world(fixture.world))
        let previous = try await content.store.documentSource(neighbor)
        let point = BlockPosition(x: 15, y: 1, z: 1)
        _ = try await content.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await content.document.save()
        let saved = try fixture.root(neighbor)
        let ticks = try XCTUnwrap(saved["fluid_ticks"]?.items)
        XCTAssertEqual(ticks.count, 1)
        XCTAssertEqual(ticks.first?["i"], .string("minecraft:water"))
        XCTAssertEqual(ticks.first?["x"], .int(16))
        fields["fluid_ticks"] = saved["fluid_ticks"]
        XCTAssertEqual(saved, .compound(fields))
        let expected = try XCTUnwrap(DocumentPersistence.world(fixture.world).source(neighbor))
        let current = try await content.store.documentSource(neighbor)
        XCTAssertNotEqual(previous?.digest, expected.digest)
        XCTAssertEqual(current?.digest, expected.digest)
        let next = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await content.document.fill(BlockSelection(next, next), with: SaveWorldFixture.glass, id: UUID())
        try await assertSaved(content.document, in: fixture.world, at: next, state: SaveWorldFixture.glass)
    }

    func testASavedNeighborRejectsAnOldPendingNeighborhoodAndKeepsAnUnrelatedDecode() async throws {
        let fixture = try fixture(extraNeighbor: true)
        defer { fixture.remove() }
        let pool = WorkPool(name: "Save neighbor receipt", count: 1)
        let store = WorldStore(world: fixture.world, io: pool)
        let document = document(fixture, store: store)
        _ = try await document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        let inputs = try await store.inputs(SaveWorldFixture.neighbor)
        let captured = try XCTUnwrap(inputs)
        _ = try await store.source(SaveWorldFixture.second)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let busy = Task { try await pool.run { gate.wait() } }
        try await waitForWork(pool, count: 1)
        let old = Task { try await store.neighborhood(captured) }
        let unrelated = Task { try await store.readTerrain(SaveWorldFixture.second) }
        try await waitForWork(pool, count: 3)
        _ = try await document.save()
        gate.signal()
        try await busy.value
        do {
            _ = try await old.value
            XCTFail("The saved neighbor cannot publish its old neighborhood")
        } catch is CancellationError {}
        let kept = try await unrelated.value
        XCTAssertEqual(kept?.address, SaveWorldFixture.second)
        let current = try await store.documentSource(SaveWorldFixture.neighbor)
        XCTAssertEqual(current?.digest, try DocumentPersistence.world(fixture.world).source(SaveWorldFixture.neighbor)?.digest)
    }

    func testAnUnchangedNeighborKeepsItsSourceAndDecodedColumn() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let neighbor = SaveWorldFixture.neighbor
        let root = try fixture.relitNeighbor(fixture.root(neighbor))
        try AnvilWriter.write([neighbor: NBTWriter.encode(root)], to: fixture.world.appendingPathComponent("region"))
        let content = DocumentContent(world: fixture.world, persistence: DocumentPersistence.world(fixture.world))
        _ = try await content.document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        let previous = await content.store.entries[neighbor]
        XCTAssertNotNil(previous?.terrain)
        _ = try await content.document.save()
        let current = await content.store.entries[neighbor]
        XCTAssertEqual(current?.source?.digest, previous?.source?.digest)
        XCTAssertEqual(current?.terrain?.fingerprint, previous?.terrain?.fingerprint)
        XCTAssertEqual(current?.touched, previous?.touched)
        XCTAssertEqual(try fixture.root(neighbor), root)
    }

    func testAnExternalNeighborChangeStillRefusesSaveAndPreservesThePendingEdit() async throws {
        let fixture = try fixture()
        defer { fixture.remove() }
        let content = DocumentContent(world: fixture.world, persistence: DocumentPersistence.world(fixture.world))
        _ = try await content.document.fill(BlockSelection(SaveWorldFixture.point, SaveWorldFixture.point), with: SaveWorldFixture.glass, id: UUID())
        _ = try await content.document.save()
        _ = try await content.store.documentSource(SaveWorldFixture.neighbor)
        var external = try SaveWorldFixture.fields(fixture.root(SaveWorldFixture.neighbor))
        external["test:external"] = .long(9_007_199_254_740_993)
        try AnvilWriter.write([SaveWorldFixture.neighbor: NBTWriter.encode(.compound(external))], to: fixture.world.appendingPathComponent("region"))
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let before = try Data(contentsOf: file)
        let point = BlockPosition(x: 17, y: 1, z: 1)
        _ = try await content.document.fill(BlockSelection(point, point), with: SaveWorldFixture.glass, id: UUID())
        do {
            _ = try await content.document.save()
            XCTFail("The external writer must remain a conflict")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed"), error.localizedDescription) }
        let status = await content.document.status()
        XCTAssertTrue(status.isDirty)
        XCTAssertTrue(status.canUndo)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try fixture.root(SaveWorldFixture.neighbor), .compound(external))
    }

    private func document(_ fixture: SaveWorldFixture, store: WorldStore) -> WorldDocument {
        WorldDocument(
            world: fixture.world, persistence: DocumentPersistence.world(fixture.world), sourcesChanged: { await store.refresh($0, affected: $1) }
        ) { try await store.documentSource($0) }
    }

    private func fixture(extraNeighbor: Bool = false) throws -> SaveWorldFixture {
        let fixture = try SaveWorldFixture()
        do {
            var roots = try fixture.original.mapValues { value -> NBT in
                var fields = try SaveWorldFixture.fields(value)
                fields["Heightmaps"] = .compound([:])
                fields["sections"] = .list(
                    type: 10,
                    try XCTUnwrap(fields["sections"]?.items).map { value in
                        var section = try SaveWorldFixture.fields(value)
                        if section["Y"]?.integer == 1 {
                            section["block_states"] = .compound(["palette": .list(type: 10, [.compound(["Name": .string("minecraft:air")])])])
                        }
                        return .compound(section)
                    })
                return .compound(fields)
            }
            if extraNeighbor {
                var fields = try SaveWorldFixture.fields(XCTUnwrap(roots[SaveWorldFixture.neighbor]))
                fields["xPos"] = .int(2)
                fields["block_entities"] = .list(type: 10, [])
                fields["block_ticks"] = .list(type: 10, [])
                fields["fluid_ticks"] = .list(type: 10, [])
                roots[ColumnAddress(x: 2, z: 0)] = .compound(fields)
            }
            try AnvilWriter.write(try roots.mapValues { try NBTWriter.encode($0) }, to: fixture.world.appendingPathComponent("region"))
            return fixture
        } catch {
            fixture.remove()
            throw error
        }
    }

    private func assertSaved(_ document: WorldDocument, in world: URL, at point: BlockPosition, state: BlockState) async throws {
        _ = try await document.save()
        let status = await document.status()
        XCTAssertFalse(status.isDirty)
        let column = try AnvilReader(world: world).read(point.column)
        XCTAssertEqual(column?.sections[point.section]?.state(point.x & 15, point.y & 15, point.z & 15), state)
    }

    private func waitForWork(_ pool: WorkPool, count: Int) async throws {
        let limit = ContinuousClock.now + .seconds(3)
        while pool.outstanding < count, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(1)) }
        XCTAssertGreaterThanOrEqual(pool.outstanding, count)
    }
}

private struct NeighborReceiptFaultBacking: DocumentBacking {
    let backing: DocumentPersistence
    private let fault = NeighborReceiptSaveFault()
    var url: URL { backing.url }
    var isWorld: Bool { backing.isWorld }
    var structureVersion: Int? { backing.structureVersion }
    func source(_ address: ColumnAddress) throws -> DocumentSource? { try backing.source(address) }
    func growthInfo() throws -> DocumentGrowthInfo { try backing.growthInfo() }
    func editingHeight() throws -> WorldHeight? { try backing.editingHeight() }
    func checkSources(_ expected: [ColumnAddress: Data]) throws { try backing.checkSources(expected) }
    init(backing: DocumentPersistence) { self.backing = backing }
    func prepare(view: DocumentView, sources: [ColumnAddress: Data], progress: @Sendable (LoadingStep) -> Void) throws -> any PreparedDocumentSave {
        let prepared = try XCTUnwrap(backing.prepare(view: view, sources: sources, progress: progress) as? DocumentWrite)
        return DocumentWrite(
            backing: backing, writes: prepared.writes, lease: prepared.lease, plan: prepared.plan, savedBacking: prepared.savedBacking,
            installFile: fault.install)
    }
}

private final class NeighborReceiptSaveFault: Sendable {
    private enum Failure: Error { case installed }
    private let failed = Mutex(false)
    func install(_ write: FileWrite) throws {
        try write.install()
        if write.file.lastPathComponent == "r.0.0.mca",
            failed.withLock({ value in
                guard !value else { return false }
                value = true
                return true
            })
        {
            throw Failure.installed
        }
    }
}
