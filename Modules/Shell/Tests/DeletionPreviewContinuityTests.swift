import Assets
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@MainActor final class DeletionPreviewContinuityTests: XCTestCase {
    func testBlockAndEntityGroupRemovalKeepTheirShownBodyThroughPartialReplacementAndHistory() async throws {
        for entities in [false, true] {
            try await withFixture(entities: entities) { fixture, _ in
                let editing = fixture.editing
                let renderer = fixture.scene.renderer
                let original = await fixture.scene.pixels()
                let before = await editing.document.snapshot()
                editing.deleteSelection()
                await editing.previewWork.wait()
                let presentation = try XCTUnwrap(editing.presentedPreview)
                let command = try XCTUnwrap(presentation.edit?.identifier)
                let ready = try XCTUnwrap(presentation.render)
                let body = try XCTUnwrap(renderer.resolvePreview(ready))
                let shown = await fixture.scene.pixels(preview: body)
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                editing.apply()
                await editing.waitForAction()
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                let retained = try XCTUnwrap(fixture.probe.snapshot.acceptedRender)
                XCTAssertEqual(fixture.probe.snapshot.accepted, [command])
                XCTAssertEqual(change.commandID, command)
                XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let accepted = await fixture.scene.pixels()
                XCTAssertGreaterThan(fixture.scene.difference(shown, accepted), 8)
                let packets = try await fixture.packets()
                let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
                XCTAssertNil(stale)
                let rejected = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, rejected), 0)
                XCTAssertEqual(packets.count, 2)
                _ = try await renderer.install([packets[0]], documentRevision: change.revision)
                let partial = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, partial), 0)
                let pending = await renderer.pendingPreviewBounds
                XCTAssertEqual(pending.isEmpty, entities)
                _ = try await renderer.install([packets[1]], documentRevision: change.revision)
                let installed = await fixture.scene.pixels()
                let reference = await fixture.scene.pixels(pending: false)
                XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
                XCTAssertEqual(fixture.scene.difference(accepted, installed), 0)
                XCTAssertGreaterThan(fixture.scene.difference(shown, installed), 8)
                let finished = await renderer.pendingPreviewBounds
                XCTAssertTrue(finished.isEmpty)
                try await fixture.assertContent(deleted: true)
                editing.undo()
                await editing.waitForAction()
                let undone = await editing.document.snapshot()
                XCTAssertEqual(undone.stateDigest, before.stateDigest)
                try await fixture.assertContent(deleted: false)
                try await fixture.installCurrent()
                let restored = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, restored), 0)
                editing.redo()
                await editing.waitForAction()
                try await fixture.assertContent(deleted: true)
                try await fixture.installCurrent()
                let repeated = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(installed, repeated), 0)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 2)
            }
        }
    }

    func testCancelBeforeAndAfterTheRemovalUploadKeepsTheOriginalFrameAndRejectsLateWork() async throws {
        for entities in [false, true] {
            for delayed in [false, true] {
                try await withFixture(entities: entities, delayed: delayed) { fixture, uploading in
                    let editing = fixture.editing
                    let before = await editing.document.snapshot()
                    let original = await fixture.scene.pixels()
                    editing.deleteSelection()
                    if let uploading {
                        await self.fulfillment(of: [uploading], timeout: 5)
                    } else {
                        await editing.previewWork.wait()
                        let body = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                        let shown = await fixture.scene.pixels(preview: body)
                        XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                    }
                    let pending = editing.previewWork.task
                    editing.cancel()
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.presentedPreview)
                    let cancelled = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(original, cancelled), 0)
                    await fixture.gate?.release()
                    await pending?.value
                    await editing.previewWork.wait()
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.presentedPreview)
                    XCTAssertNil(editing.previewFailure)
                    XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
                    let late = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(original, late), 0)
                    let after = await editing.document.snapshot()
                    XCTAssertEqual(after.stateDigest, before.stateDigest)
                    try await fixture.assertContent(deleted: false)
                    let history = await editing.document.history()
                    XCTAssertEqual(history.entries.count, 1)
                }
            }
        }
    }

    func testColdImmediateRemovalKeepsRedIntentUntilReplacementWithoutPreparingAGPUPreview() async throws {
        try await withFixture(entities: false) { fixture, _ in
            let editing = fixture.editing
            let renderer = fixture.scene.renderer
            let original = await fixture.scene.pixels()
            editing.setApplyImmediately(true)
            editing.deleteSelection()
            await editing.waitForAction()
            XCTAssertEqual(fixture.probe.snapshot.preparations, 0)
            XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
            let change = try XCTUnwrap(fixture.probe.snapshot.change)
            let marked = await fixture.scene.pixels()
            XCTAssertGreaterThan(fixture.redDifference(original, marked), 8)
            let packets = try await fixture.packets()
            let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
            XCTAssertNil(stale)
            let rejected = await fixture.scene.pixels()
            XCTAssertEqual(fixture.scene.difference(marked, rejected), 0)
            _ = try await renderer.install([packets[0]], documentRevision: change.revision)
            let partial = await fixture.scene.pixels()
            XCTAssertGreaterThan(fixture.redDifference(original, partial), 8)
            let pending = await renderer.pendingPreviewBounds
            XCTAssertFalse(pending.isEmpty)
            _ = try await renderer.install([packets[1]], documentRevision: change.revision)
            let installed = await fixture.scene.pixels()
            let reference = await fixture.scene.pixels(pending: false)
            XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
            XCTAssertGreaterThan(fixture.scene.difference(original, installed), 8)
            let finished = await renderer.pendingPreviewBounds
            XCTAssertTrue(finished.isEmpty)
            try await fixture.assertContent(deleted: true)
        }
    }

    private func withFixture(
        entities: Bool, delayed: Bool = false,
        verify: @MainActor (DeletionContinuityFixture, XCTestExpectation?) async throws -> Void
    ) async throws {
        let uploading = delayed ? expectation(description: "Removal upload held, entities \(entities)") : nil
        let gate = uploading.map(PlacementBodyReadGate.init)
        let fixture = try await DeletionContinuityFixture(entities: entities, gate: gate)
        do {
            try await verify(fixture, uploading)
        } catch {
            await fixture.finish()
            throw error
        }
        await fixture.finish()
    }
}

@MainActor private final class DeletionContinuityFixture {
    let scene: HandoffRenderFixture
    let editing: EditingSession
    let gate: PlacementBodyReadGate?
    let probe = PlacementBodyProbe()
    let entities: Bool
    let bounds: BlockSelection
    let selection = BlockSelection(.init(x: 15, y: 4, z: 0), .init(x: 16, y: 4, z: 0))
    let original: BlockClipboard
    let selected: Set<EntityIdentity>

    init(entities: Bool, gate: PlacementBodyReadGate?) async throws {
        self.entities = entities
        self.gate = gate
        let materials = entities ? try await Task.detached { try TestResources.java1211Materials() }.value : nil
        let scene = try await HandoffRenderFixture(focus: SIMD3(16, entities ? 5.5 : 4.5, 0.5), materials: materials)
        self.scene = scene
        let renderer = scene.renderer
        let probe = probe
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/deletion-continuity/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil, probe.prepare() == 1 { await gate?.wait() }
                return try await renderer.prepareEditorPreview(geometry)
            },
            acceptPreview: { ready, change, erasing in
                if let render = renderer.resolvePreview(ready) { probe.accept(render, change: change) }
                await renderer.commitPreview(ready, revision: change.revision, addresses: change.affected, erasing: erasing)
            },
            acceptBounds: { bounds, change, erasing in
                await renderer.commitPreviewBounds(bounds, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { change in
            probe.change(change)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
        }
        editing.exportMaterials = scene.materials
        editing.setApplyImmediately(false)
        let size = SIMD3(4, entities ? 3 : 1, entities ? 2 : 1)
        let child = Self.entity(101, x: 1.5, y: 1.75, kind: "chicken")
        let roots = entities ? [Self.entity(1, x: 1.5, passengers: [child]), Self.entity(2, x: 2.5), Self.entity(3, x: 3.5)] : []
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: (0..<size.x * size.y * size.z).map { $0 < size.x * size.z ? 1 : 0 }, objects: [], entities: roots)
        let bounds = value.selection(at: .init(x: 14, y: 4, z: 0))
        self.bounds = bounds
        let seed = try await document.edit([RegionEdit(selection: bounds, pasting: value)], label: "Setup", id: UUID())
        original = try await document.readSelection(bounds)
        var values: [WorldEntity] = []
        for address in bounds.columns { values += try await document.column(address)?.entities ?? [] }
        let targets = Array(values.filter { $0.vehicle == nil }.sorted { $0.position.x < $1.position.x }.prefix(2))
        selected = try Set(targets.map { try XCTUnwrap(EntityIdentity($0.data)) })
        await editing.refreshStatus()
        if entities {
            XCTAssertEqual(targets.count, 2)
            try await editing.selectEntities(targets)
        } else {
            editing.select(selection)
            await editing.waitForSelection()
        }
        await editing.previewWork.wait()
        _ = await renderer.retain(Set(bounds.columns), revision: 2)
        let packets = try await packets()
        if entities { XCTAssertTrue(packets.allSatisfy { !$0.entityRanges.isEmpty }) }
        _ = try await renderer.install(packets, documentRevision: seed.revision)
    }

    private static func entity(_ id: Int, x: Double, y: Double = 1, kind: String = "pig", passengers: [NBT] = []) -> NBT {
        var fields: [String: NBT] = [
            "id": .string("minecraft:" + kind), "UUID": .ints([0, 0, 0, Int32(id)]),
            "Pos": .list(type: 6, [.double(x), .double(y), .double(0.5)]), "Rotation": .list(type: 5, [.float(27), .float(9)]),
            "Foreign": .compound(["Long": .long(9_007_199_254_740_993), "Short": .short(3), "Empty": .list(type: 10, [])]),
        ]
        if !passengers.isEmpty { fields["Passengers"] = .list(type: 10, passengers) }
        return .compound(fields)
    }

    func packets() async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns { columns[address] = try await editing.document.column(address) }
        return try bounds.columns.sorted().map { address in
            let column = try XCTUnwrap(columns[address])
            let packet = TerrainMesher.build(column, neighbors: columns, materials: scene.materials)
            guard let library = scene.materials.objects else { return packet }
            return try ObjectMesher(library: library, materials: scene.materials).attach(to: packet, column: column, neighbors: columns)
        }
    }

    func installCurrent() async throws {
        let revision = await editing.document.revision
        let packets = try await packets()
        _ = try await scene.renderer.install(packets, documentRevision: revision)
    }

    func assertContent(deleted: Bool, file: StaticString = #filePath, line: UInt = #line) async throws {
        let value = try await editing.document.readSelection(bounds)
        let expected = try (original.entities ?? []).filter { entry in
            if !deleted { return true }
            return !selected.contains(try XCTUnwrap(EntityIdentity(entry)))
        }
        XCTAssertEqual(
            try XCTUnwrap(EntityIdentity.indexed(value.entities ?? [])), try XCTUnwrap(EntityIdentity.indexed(expected)), file: file, line: line)
        for y in 0..<value.size.y {
            for z in 0..<value.size.z {
                for x in 0..<value.size.x {
                    let point = BlockPosition(x: x, y: y, z: z)
                    let removed = !entities && deleted && selection.contains(bounds.lower + SIMD3(x, y, z))
                    XCTAssertEqual(value.state(point), removed ? BlockState.air : original.state(point), file: file, line: line)
                }
            }
        }
    }

    func redDifference(_ original: [UInt8], _ frame: [UInt8]) -> Int {
        stride(from: 0, to: frame.count, by: 4).reduce(0) { count, offset in
            let changed = (0..<3).contains { abs(Int(original[offset + $0]) - Int(frame[offset + $0])) > 8 }
            let red = Int(frame[offset + 2])
            return count + (changed && red > Int(frame[offset]) + 20 && red > Int(frame[offset + 1]) + 20 ? 1 : 0)
        }
    }

    func finish() async {
        let pending = editing.previewWork.task
        await gate?.release()
        await pending?.value
        await editing.finish()
        await scene.renderer.finish()
    }
}
