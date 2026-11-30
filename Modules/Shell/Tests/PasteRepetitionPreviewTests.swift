import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@MainActor final class PasteRepetitionPreviewTests: XCTestCase {
    func testRepeatedPasteKeepsItsPreviewUntilAllReplacementColumnsAreInstalled() async throws {
        for direction in BlockDirection.allCases {
            let accepted = expectation(description: "Repeated Paste accepted \(direction)")
            try await withFixture(direction: direction, heldUpload: 1, accepted: accepted) { fixture, uploading in
                let editing = fixture.editing
                let renderer = fixture.scene.renderer
                let original = await fixture.scene.pixels()
                let before = await editing.document.snapshot()
                editing.pasteAtOriginalPosition()
                await self.fulfillment(of: [uploading], timeout: 5)
                let preparing = editing.previewWork.task
                let unaccepted = await editing.document.snapshot()
                XCTAssertEqual(unaccepted.stateDigest, before.stateDigest)
                await fixture.gate.release()
                await preparing?.value
                await editing.previewWork.wait()
                let presentation = try XCTUnwrap(editing.presentedPreview)
                let ready = try XCTUnwrap(presentation.render)
                let body = try XCTUnwrap(renderer.resolvePreview(ready))
                XCTAssertFalse(presentation.isPlacementBody)
                XCTAssertEqual(presentation.proposal.extent, fixture.target)
                XCTAssertEqual(editing.selection, fixture.source)
                let shown = await fixture.scene.pixels(preview: body)
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                editing.apply()
                await self.fulfillment(of: [accepted], timeout: 5)
                await editing.waitForAction()
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                let retained = try XCTUnwrap(fixture.probe.snapshot.acceptedRender)
                XCTAssertEqual(fixture.probe.snapshot.accepted, [try XCTUnwrap(change.commandID)])
                XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                XCTAssertEqual(editing.selection, fixture.target)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let acceptedFrame = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(shown, acceptedFrame), 0)
                let rejected = try await renderer.install(fixture.packets(fixture.result), documentRevision: change.revision - 1)
                XCTAssertNil(rejected)
                let afterStale = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(shown, afterStale), 0)
                let addresses = fixture.target.columns.sorted()
                XCTAssertGreaterThan(addresses.count, 1)
                _ = try await renderer.install(fixture.packets(fixture.result, addresses: [addresses[0]]), documentRevision: change.revision)
                let partial = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(shown, partial), 0)
                let pending = await renderer.pendingPreviewBounds
                XCTAssertFalse(pending.isEmpty)
                _ = try await renderer.install(fixture.packets(fixture.result, addresses: Array(addresses.dropFirst())), documentRevision: change.revision)
                let installed = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(shown, installed), 0)
                let finished = await renderer.pendingPreviewBounds
                XCTAssertTrue(finished.isEmpty)
                try await fixture.assertContent(fixture.result)
                XCTAssertNil(editing.presentedPreview)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 2)
                XCTAssertEqual(history.entries.last?.label, "Paste")
                editing.undo()
                await editing.waitForAction()
                XCTAssertEqual(editing.selection, fixture.source)
                let undone = await editing.document.snapshot()
                XCTAssertEqual(undone.stateDigest, before.stateDigest)
                try await fixture.assertContent(fixture.original)
                editing.redo()
                await editing.waitForAction()
                XCTAssertEqual(editing.selection, fixture.target)
                try await fixture.assertContent(fixture.result)
            }
        }
    }

    func testCancellingBeforeAndAfterPreviewUploadRestoresTheSourceAndRejectsLateFrames() async throws {
        for afterUpload in [false, true] {
            try await withFixture(direction: .up, heldUpload: 1) { fixture, uploading in
                let editing = fixture.editing
                let before = await editing.document.snapshot()
                let original = await fixture.scene.pixels()
                editing.pasteAtOriginalPosition()
                await self.fulfillment(of: [uploading], timeout: 5)
                let preparing = editing.previewWork.task
                if afterUpload {
                    await fixture.gate.release()
                    await preparing?.value
                    await editing.previewWork.wait()
                    let body = try XCTUnwrap(fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                    let shown = await fixture.scene.pixels(preview: body)
                    XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                }
                editing.cancel()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertEqual(editing.selection, fixture.source)
                let cancelled = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, cancelled), 0)
                await fixture.gate.release()
                await preparing?.value
                await editing.previewWork.wait()
                await editing.placementBodyWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNil(editing.previewFailure)
                XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
                let late = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, late), 0)
                let after = await editing.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                try await fixture.assertContent(fixture.original)
            }
        }
    }

    private func withFixture(
        direction: BlockDirection, heldUpload: Int, accepted: XCTestExpectation? = nil,
        verify: @MainActor (PasteRepetitionRenderFixture, XCTestExpectation) async throws -> Void
    ) async throws {
        let uploading = expectation(description: "Repeated Paste upload \(heldUpload) held \(direction)")
        let gate = PlacementBodyReadGate(uploading)
        let fixture = try await PasteRepetitionRenderFixture(direction: direction, gate: gate, heldUpload: heldUpload, accepted: accepted)
        do {
            try await verify(fixture, uploading)
        } catch {
            await fixture.finish()
            throw error
        }
        await fixture.finish()
    }
}

@MainActor private final class PasteRepetitionRenderFixture {
    let scene: HandoffRenderFixture
    let editing: EditingSession
    let gate: PlacementBodyReadGate
    let probe = PlacementBodyProbe()
    let source: BlockSelection
    let target: BlockSelection
    let original: Set<BlockPosition>
    let result: Set<BlockPosition>

    init(direction: BlockDirection, gate: PlacementBodyReadGate, heldUpload: Int, accepted: XCTestExpectation?) async throws {
        self.gate = gate
        let axis = direction.vector.x != 0 ? 0 : direction.vector.y != 0 ? 1 : 2
        var size = SIMD3(2, 2, 3)
        size[axis] = 1
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])],
            indices: (0..<size.x * size.y * size.z).map { $0 == 0 ? 0 : 1 }, objects: [])
        let source = value.selection(at: .init(x: 15, y: 4, z: 15))
        self.source = source
        let delta = direction.vector &* SIMD3(repeating: 2)
        let target = source.union(BlockSelection(source.lower + delta, source.upper + delta))
        self.target = target
        var points: Set<BlockPosition> = []
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where value.state(.init(x: x, y: y, z: z))?.isAir == false {
                    points.insert(source.lower + SIMD3(x, y, z))
                }
            }
        }
        original = points
        result = Set(points.flatMap { point in (0...2).map { point + direction.vector &* SIMD3(repeating: $0) } })
        let scene = try await HandoffRenderFixture(focus: (target.lower.vector + target.upper.vector) * 0.5 + SIMD3(repeating: 0.5))
        self.scene = scene
        let renderer = scene.renderer
        let probe = probe
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/paste-repetition/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        editing = EditingSession(
            document: document,
            showPreview: { geometry in
                if geometry != nil, probe.prepare() == heldUpload { await gate.wait() }
                return try await renderer.prepareEditorPreview(geometry)
            },
            acceptPreview: { ready, change, erasing in
                if let render = renderer.resolvePreview(ready) { probe.accept(render, change: change) }
                await renderer.commitPreview(ready, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { change in
            let first = probe.snapshot.change == nil
            probe.change(change)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            if first { accepted?.fulfill() }
        }
        editing.exportMaterials = scene.materials
        editing.setApplyImmediately(false)
        let seed = try await document.edit([RegionEdit(selection: source, pasting: value)], label: "Setup", id: UUID())
        await editing.refreshStatus()
        editing.select(source)
        await editing.waitForSelection()
        editing.copy()
        await editing.waitForAction()
        try await acceptPasteOptions(.init(includeAir: false, copies: 3, step: direction.vector), for: .clipboard, in: editing)
        _ = await renderer.retain(Set(target.columns), revision: 2)
        _ = try await renderer.install(packets(original), documentRevision: seed.revision)
    }

    func packets(_ points: Set<BlockPosition>, addresses: [ColumnAddress]? = nil) throws -> [TerrainPacket] {
        let grouped = Dictionary(grouping: points, by: \.column)
        let scope = Set(target.columns).union(target.columns.flatMap(\.neighbors))
        let columns = Dictionary(
            uniqueKeysWithValues: scope.map { address in
                var sections: [Int: SectionPage] = [:]
                if let values = grouped[address] {
                    var indices = [UInt16](repeating: 0, count: 4096)
                    for point in values { indices[point.index] = 1 }
                    sections[0] = SectionPage(y: 0, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices)
                }
                return (address, ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0))
            })
        return try (addresses ?? target.columns.sorted()).map { address in
            TerrainMesher.build(try XCTUnwrap(columns[address]), neighbors: columns, materials: scene.materials)
        }
    }

    func assertContent(_ expected: Set<BlockPosition>, file: StaticString = #filePath, line: UInt = #line) async throws {
        let value = try await editing.document.readSelection(target)
        let size = value.size
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x {
                    let local = BlockPosition(x: x, y: y, z: z)
                    XCTAssertEqual(
                        value.state(local)?.name, expected.contains(target.lower + SIMD3(x, y, z)) ? "minecraft:stone" : "minecraft:air", file: file,
                        line: line)
                }
            }
        }
    }

    func finish() async {
        await gate.release()
        await editing.finish()
        await scene.renderer.finish()
    }
}
