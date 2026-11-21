import Assets
import Document
import Editing
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@MainActor final class ReplacementPreviewContinuityTests: XCTestCase {
    func testValidParameterChangesKeepTheShownMaterialAndCancelRejectsTheLateReplacement() async throws {
        for all in [false, true] {
            try await withFixture(all: all) { fixture in
                let editing = fixture.editing
                let before = await editing.document.snapshot()
                let original = await fixture.scene.pixels()
                editing.proposeReplacement()
                await editing.previewWork.wait()
                let first = try XCTUnwrap(editing.presentedPreview?.render)
                let firstBody = try XCTUnwrap(fixture.scene.renderer.resolvePreview(first))
                let shown = await fixture.scene.pixels(preview: firstBody)
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                let clearCount = fixture.uploads.clears
                let began = expectation(description: "Updated replacement upload held")
                let gate = PlacementBodyReadGate(began)
                fixture.uploads.next = gate
                editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
                XCTAssertFalse(editing.canApplyPreview)
                editing.refreshReplacement()
                XCTAssertEqual(editing.presentedPreview?.render?.identity, first.identity)
                await fulfillment(of: [began], timeout: 5)
                XCTAssertEqual(fixture.uploads.clears, clearCount)
                let pending = editing.previewWork.task
                XCTAssertEqual(editing.presentedPreview?.render?.identity, first.identity)
                XCTAssertEqual(fixture.uploads.clears, clearCount)
                let held = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(shown, held), 0)
                let during = await editing.document.snapshot()
                XCTAssertEqual(during.stateDigest, before.stateDigest)
                await gate.release()
                await pending?.value
                await editing.previewWork.wait()
                let second = try XCTUnwrap(editing.presentedPreview?.render)
                XCTAssertEqual(fixture.uploads.clears, clearCount)
                XCTAssertNotEqual(second.identity, first.identity)
                let updated = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(second))
                XCTAssertGreaterThan(fixture.scene.difference(shown, updated), 8)
                let cancelling = expectation(description: "Cancelled replacement upload held")
                let cancelledGate = PlacementBodyReadGate(cancelling)
                fixture.uploads.next = cancelledGate
                editing.materialModel.replacement.blockIdentifier = "minecraft:air"
                editing.refreshReplacement()
                XCTAssertEqual(editing.presentedPreview?.render?.identity, second.identity)
                await fulfillment(of: [cancelling], timeout: 5)
                let cancelledWork = editing.previewWork.task
                let lastShown = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(updated, lastShown), 0)
                editing.cancel()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let cancelled = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, cancelled), 0)
                await cancelledGate.release()
                await cancelledWork?.value
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let late = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, late), 0)
                editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
                editing.proposeReplacement()
                await editing.previewWork.wait()
                editing.materialModel.replacement.filterExpression = "solid &"
                editing.refreshReplacement()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNotNil(editing.replacementFailure)
                XCTAssertFalse(editing.canApplyPreview)
                let invalid = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, invalid), 0)
                editing.materialModel.replacement.filterExpression = ""
                editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
                editing.refreshReplacement()
                await editing.previewWork.wait()
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                let recovered = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(updated, recovered), 0)
                let after = await editing.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
            }
        }
    }

    func testMaterialAndAirReplacementKeepTheirResultThroughPartialMeshesAndUndoRedo() async throws {
        for all in [false, true] {
            for target in ["minecraft:dirt", "minecraft:air"] {
                try await withFixture(all: all) { fixture in
                    let editing = fixture.editing
                    let renderer = fixture.scene.renderer
                    let before = await editing.document.snapshot()
                    let original = await fixture.scene.pixels()
                    editing.materialModel.replacement.blockIdentifier = target
                    editing.proposeReplacement()
                    await editing.previewWork.wait()
                    let presentation = try XCTUnwrap(editing.presentedPreview)
                    let body = try XCTUnwrap(renderer.resolvePreview(presentation.render))
                    let command = try XCTUnwrap(presentation.edit?.identifier)
                    let shown = await fixture.scene.pixels(preview: body)
                    XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                    XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                    editing.apply()
                    await editing.waitForAction()
                    let change = try XCTUnwrap(fixture.probe.snapshot.change)
                    let retained = try XCTUnwrap(fixture.probe.snapshot.acceptedRender)
                    XCTAssertEqual(change.commandID, command)
                    XCTAssertEqual(fixture.probe.snapshot.accepted, [command])
                    XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                    XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                    XCTAssertNil(editing.preview)
                    XCTAssertNil(editing.presentedPreview)
                    let accepted = await fixture.scene.pixels()
                    let packets = try await fixture.packets()
                    let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
                    XCTAssertNil(stale)
                    let rejected = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(accepted, rejected), 0)
                    XCTAssertEqual(packets.count, 2)
                    _ = try await renderer.install([packets[0]], documentRevision: change.revision)
                    let partial = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(accepted, partial), 0)
                    _ = try await renderer.install([packets[1]], documentRevision: change.revision)
                    let installed = await fixture.scene.pixels()
                    let reference = await fixture.scene.pixels(pending: false)
                    XCTAssertEqual(fixture.scene.difference(accepted, installed), 0)
                    XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
                    try await fixture.assertContent(target: target)
                    editing.undo()
                    await editing.waitForAction()
                    let undone = await editing.document.snapshot()
                    XCTAssertEqual(undone.stateDigest, before.stateDigest)
                    try await fixture.assertContent(target: nil)
                    try await fixture.installCurrent()
                    let restored = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(original, restored), 0)
                    editing.redo()
                    await editing.waitForAction()
                    try await fixture.assertContent(target: target)
                    try await fixture.installCurrent()
                    let repeated = await fixture.scene.pixels()
                    XCTAssertEqual(fixture.scene.difference(installed, repeated), 0)
                    let history = await editing.document.history()
                    XCTAssertEqual(history.entries.count, 2)
                }
            }
        }
    }

    func testApplyDuringAChangedMaterialUploadAcceptsTheNewInputWithoutTheOldBody() async throws {
        for all in [false, true] {
            try await withFixture(all: all) { fixture in
                let editing = fixture.editing
                editing.proposeReplacement()
                await editing.previewWork.wait()
                let oldCommand = try XCTUnwrap(editing.presentedPreview?.edit?.identifier)
                let oldFrame = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                let began = expectation(description: "Replacement upload held during acceptance")
                let gate = PlacementBodyReadGate(began)
                fixture.uploads.next = gate
                editing.materialModel.replacement.blockIdentifier = "minecraft:gold_block"
                editing.refreshReplacement()
                await self.fulfillment(of: [began], timeout: 5)
                let pending = editing.previewWork.task
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                editing.apply()
                let deadline = Date(timeIntervalSinceNow: 5)
                while fixture.probe.snapshot.change == nil, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
                let acceptedBeforeRelease = fixture.probe.snapshot.change != nil
                if !acceptedBeforeRelease { await gate.release() }
                XCTAssertTrue(acceptedBeforeRelease)
                await editing.waitForAction()
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                XCTAssertNotEqual(change.commandID, oldCommand)
                XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
                try await fixture.assertContent(target: "minecraft:gold_block")
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                try await fixture.installCurrent()
                let installed = await fixture.scene.pixels()
                XCTAssertGreaterThan(fixture.scene.difference(oldFrame, installed), 8)
                await gate.release()
                await pending?.value
                await editing.previewWork.wait()
                XCTAssertNil(editing.presentedPreview)
                let late = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(installed, late), 0)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 2)
            }
        }
    }

    func testColdImmediateReplacementKeepsBoundsUntilBothMeshesWithoutPreparingAPreview() async throws {
        for all in [false, true] {
            try await withFixture(all: all) { fixture in
                let editing = fixture.editing
                let renderer = fixture.scene.renderer
                let original = await fixture.scene.pixels()
                editing.setApplyImmediately(true)
                editing.proposeReplacement()
                await editing.waitForAction()
                XCTAssertEqual(fixture.uploads.requests, 0)
                XCTAssertTrue(fixture.probe.snapshot.accepted.isEmpty)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                let marked = await fixture.scene.pixels()
                let packets = try await fixture.packets()
                XCTAssertEqual(packets.count, 2)
                let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
                XCTAssertNil(stale)
                let rejected = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(marked, rejected), 0)
                _ = try await renderer.install([packets[0]], documentRevision: change.revision)
                let pending = await renderer.pendingPreviewBounds
                XCTAssertFalse(pending.isEmpty)
                _ = try await renderer.install([packets[1]], documentRevision: change.revision)
                let installed = await fixture.scene.pixels()
                let reference = await fixture.scene.pixels(pending: false)
                XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
                XCTAssertGreaterThan(fixture.scene.difference(original, installed), 8)
                let finished = await renderer.pendingPreviewBounds
                XCTAssertTrue(finished.isEmpty)
                try await fixture.assertContent(target: "minecraft:dirt")
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 2)
            }
        }
    }

    private func withFixture(all: Bool, verify: @MainActor (ReplacementContinuityFixture) async throws -> Void) async throws {
        let fixture = try await ReplacementContinuityFixture(all: all)
        do {
            try await verify(fixture)
        } catch {
            await fixture.finish()
            throw error
        }
        await fixture.finish()
    }
}

@MainActor private final class ReplacementContinuityFixture {
    let scene: HandoffRenderFixture
    let editing: EditingSession
    let uploads = HandoffUploadProbe()
    let probe = PlacementBodyProbe()
    let bounds = BlockSelection(.init(x: 14, y: 4, z: 0), .init(x: 17, y: 4, z: 1))
    let selection = BlockSelection(.init(x: 15, y: 4, z: 0), .init(x: 16, y: 4, z: 1))
    let original: BlockClipboard
    let all: Bool

    init(all: Bool) async throws {
        self.all = all
        let colors: [(String, [UInt8])] = [("stone", [255, 255, 255, 255]), ("dirt", [110, 70, 40, 255]), ("gold_block", [240, 200, 40, 255])]
        let materials = MaterialLibrary(
            textures: colors.map { name, color in TexturePixels(name: name, rgba: (0..<256).flatMap { _ in color }) },
            layers: ["stone": 0, "dirt": 1, "gold_block": 2])
        let scene = try await HandoffRenderFixture(focus: SIMD3(16, 4.5, 1), materials: materials)
        self.scene = scene
        let renderer = scene.renderer
        let probe = probe
        let uploads = uploads
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/replacement-continuity/" + UUID().uuidString)) { address in
            DocumentSource(column: ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0), digest: Data([1]))
        }
        editing = EditingSession(
            document: document, showPreview: { try await uploads.show($0, renderer: renderer) },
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
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(4, 1, 2),
            palette: [.init(name: "minecraft:stone", properties: [:]), .init(name: "minecraft:dirt", properties: [:]), .air],
            indices: [0, 0, 0, 0, 0, 1, all ? 2 : 0, 0], objects: [])
        let seed = try await document.edit([RegionEdit(selection: bounds, pasting: value)], label: "Setup", id: UUID())
        original = try await document.readSelection(bounds)
        await editing.refreshStatus()
        editing.select(selection)
        await editing.waitForSelection()
        await editing.previewWork.wait()
        editing.materialModel.replaceAll = all
        editing.materialModel.replaceIdentifier = "minecraft:stone"
        editing.materialModel.replacement.blockIdentifier = "minecraft:dirt"
        _ = await renderer.retain(Set(bounds.columns), revision: 2)
        let packets = try await packets()
        _ = try await renderer.install(packets, documentRevision: seed.revision)
    }

    func packets() async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in bounds.columns { columns[address] = try await editing.document.column(address) }
        return try bounds.columns.sorted().map { address in
            TerrainMesher.build(try XCTUnwrap(columns[address]), neighbors: columns, materials: scene.materials)
        }
    }

    func installCurrent() async throws {
        let revision = await editing.document.revision
        let packets = try await packets()
        _ = try await scene.renderer.install(packets, documentRevision: revision)
    }

    func assertContent(target: String?, file: StaticString = #filePath, line: UInt = #line) async throws {
        let current = try await editing.document.readSelection(bounds)
        for z in 0..<current.size.z {
            for x in 0..<current.size.x {
                let point = BlockPosition(x: x, y: 0, z: z)
                let before = original.state(point)
                let changed = target != nil && (all || before?.name == "minecraft:stone") && selection.contains(bounds.lower + SIMD3(x, 0, z))
                XCTAssertEqual(current.state(point)?.name, changed ? target : before?.name, file: file, line: line)
            }
        }
    }

    func finish() async {
        let pending = editing.previewWork.task
        await uploads.next?.release()
        await uploads.active?.release()
        await pending?.value
        await editing.finish()
        await scene.renderer.finish()
    }
}
