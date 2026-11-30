import Document
import Editing
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@MainActor final class GenerationPreviewContinuityTests: XCTestCase {
    func testBothGeneratorsKeepThePublishedBodyWhileTheirCalculationAndUploadAreHeld() async throws {
        for generator in StructureGenerator.allCases {
            try await withFixture { fixture in
                let editing = fixture.editing
                let before = await editing.document.snapshot()
                try await fixture.generate(generator)
                let first = try XCTUnwrap(editing.presentedPreview?.render)
                let shown = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(first))
                let clearCount = fixture.uploads.clears
                let calculating = expectation(description: "Generator calculation held \(generator)")
                let release = DispatchSemaphore(value: 0)
                defer { release.signal() }
                let pool = editing.files
                let blocking = Task {
                    try await pool.run {
                        calculating.fulfill()
                        release.wait()
                    }
                }
                await fulfillment(of: [calculating], timeout: 5)
                let uploading = expectation(description: "Generator upload held \(generator)")
                let gate = PlacementBodyReadGate(uploading)
                fixture.uploads.next = gate
                editing.generationModel.profile.clearance += 1
                editing.refreshGeneration()
                let deadline = Date(timeIntervalSinceNow: 5)
                while pool.outstanding < 2, Date() < deadline { try await Task.sleep(for: .milliseconds(1)) }
                XCTAssertGreaterThanOrEqual(pool.outstanding, 2)
                XCTAssertTrue(editing.preparingGeneration)
                XCTAssertFalse(editing.canApplyPreview)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, first.identity)
                let calculatingFrame = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(shown, calculatingFrame), 0)
                release.signal()
                try await blocking.value
                await editing.waitForAction()
                await fulfillment(of: [uploading], timeout: 5)
                let pending = editing.previewWork.task
                XCTAssertTrue(editing.hasGenerationPreview)
                XCTAssertFalse(editing.canApplyPreview)
                XCTAssertEqual(editing.presentedPreview?.render?.identity, first.identity)
                XCTAssertEqual(fixture.uploads.clears, clearCount)
                let uploadingFrame = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(shown, uploadingFrame), 0)
                await gate.release()
                await pending?.value
                await editing.previewWork.wait()
                let current = try XCTUnwrap(editing.presentedPreview?.render)
                XCTAssertNotEqual(current.identity, first.identity)
                XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
                let updated = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(current))
                XCTAssertGreaterThan(fixture.scene.difference(shown, updated), 8)
                let after = await editing.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
            }
        }
    }

    func testCancellingEitherGeneratorDuringUploadRestoresTheSourceAndRejectsTheLateBody() async throws {
        for generator in StructureGenerator.allCases {
            try await withFixture { fixture in
                let editing = fixture.editing
                let before = await editing.document.snapshot()
                let original = await fixture.scene.pixels()
                try await fixture.generate(generator)
                let first = try XCTUnwrap(editing.presentedPreview?.render)
                let shown = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(first))
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                let uploading = expectation(description: "Cancelled generator upload held \(generator)")
                let gate = PlacementBodyReadGate(uploading)
                fixture.uploads.next = gate
                editing.generationModel.profile.clearance += 1
                editing.refreshGeneration()
                await editing.waitForAction()
                await fulfillment(of: [uploading], timeout: 5)
                let pending = editing.previewWork.task
                let held = await fixture.scene.pixels(preview: fixture.scene.renderer.resolvePreview(editing.presentedPreview?.render))
                XCTAssertEqual(fixture.scene.difference(shown, held), 0)
                editing.cancel()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let cancelled = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, cancelled), 0)
                await gate.release()
                await pending?.value
                await editing.previewWork.wait()
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                XCTAssertNil(editing.previewFailure)
                let late = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, late), 0)
                let after = await editing.document.snapshot()
                XCTAssertEqual(after.stateDigest, before.stateDigest)
                let history = await editing.document.history()
                XCTAssertTrue(history.entries.isEmpty)
            }
        }
    }

    func testBothGeneratedBodiesSurvivePartialInstallationAndHistoryRestoresTheirDataAndFrames() async throws {
        for generator in StructureGenerator.allCases {
            try await withFixture { fixture in
                let editing = fixture.editing
                let renderer = fixture.scene.renderer
                let before = await editing.document.snapshot()
                let original = await fixture.scene.pixels()
                try await fixture.generate(generator)
                let presentation = try XCTUnwrap(editing.presentedPreview)
                let body = try XCTUnwrap(renderer.resolvePreview(presentation.render))
                let command = try XCTUnwrap(presentation.edit?.identifier)
                let shown = await fixture.scene.pixels(preview: body)
                XCTAssertGreaterThan(fixture.scene.difference(original, shown), 8)
                editing.apply()
                await editing.waitForAction()
                let change = try XCTUnwrap(fixture.probe.snapshot.change)
                XCTAssertEqual(change.commandID, command)
                XCTAssertEqual(fixture.probe.snapshot.accepted, [command])
                let retained = try XCTUnwrap(fixture.probe.snapshot.acceptedRender)
                XCTAssertTrue(retained.geometry?.buffer === body.geometry?.buffer)
                XCTAssertTrue(retained.mask.buffer === body.mask.buffer)
                XCTAssertNil(editing.preview)
                XCTAssertNil(editing.presentedPreview)
                let accepted = await fixture.scene.pixels()
                let packets = try await fixture.packets()
                XCTAssertGreaterThan(packets.count, 1)
                XCTAssertTrue(fixture.source.bounds.columns.contains(packets[0].address))
                let stale = try await renderer.install(packets, documentRevision: change.revision - 1)
                XCTAssertNil(stale)
                let rejected = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, rejected), 0)
                _ = try await renderer.install([packets[0]], documentRevision: change.revision)
                let partial = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(accepted, partial), 0)
                let pending = await renderer.pendingPreviewBounds
                XCTAssertFalse(pending.isEmpty)
                _ = try await renderer.install(Array(packets.dropFirst()), documentRevision: change.revision)
                let installed = await fixture.scene.pixels()
                let reference = await fixture.scene.pixels(pending: false)
                XCTAssertEqual(fixture.scene.difference(accepted, installed), 0)
                XCTAssertEqual(fixture.scene.difference(installed, reference), 0)
                let finished = await renderer.pendingPreviewBounds
                XCTAssertTrue(finished.isEmpty)
                let after = await editing.document.snapshot()
                XCTAssertNotEqual(after.stateDigest, before.stateDigest)
                editing.undo()
                await editing.waitForAction()
                let undone = await editing.document.snapshot()
                XCTAssertEqual(undone.stateDigest, before.stateDigest)
                try await fixture.installCurrent()
                let restored = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(original, restored), 0)
                editing.redo()
                await editing.waitForAction()
                let redone = await editing.document.snapshot()
                XCTAssertEqual(redone.stateDigest, after.stateDigest)
                try await fixture.installCurrent()
                let repeated = await fixture.scene.pixels()
                XCTAssertEqual(fixture.scene.difference(installed, repeated), 0)
                let history = await editing.document.history()
                XCTAssertEqual(history.entries.count, 1)
                XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.source.file.path))
            }
        }
    }

    private func withFixture(verify: @MainActor (GenerationContinuityFixture) async throws -> Void) async throws {
        let fixture = try await GenerationContinuityFixture()
        do {
            try await verify(fixture)
        } catch {
            await fixture.finish()
            throw error
        }
        await fixture.finish()
    }
}

@MainActor private final class GenerationContinuityFixture {
    let source: StructureSource
    let scene: HandoffRenderFixture
    let editing: EditingSession
    let uploads = HandoffUploadProbe()
    let probe = PlacementBodyProbe()
    var retained: Set<ColumnAddress>

    init() async throws {
        let size = SIMD3(8, 6, 8)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where y == 0 || y == size.y - 1 || x == 0 || z == 0 || x == size.x - 1 || z == size.z - 1 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
        let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/generation-continuity/" + UUID().uuidString + ".nbt"))
        self.source = source
        retained = Set(source.bounds.columns)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let scene = try await HandoffRenderFixture(focus: SIMD3(4, 1, 4), materials: materials)
        self.scene = scene
        let renderer = scene.renderer
        let probe = probe
        let uploads = uploads
        let document = DocumentContent(world: source.file, structure: source, persistence: DocumentPersistence.structure(source)).document
        editing = EditingSession(
            document: document, structure: source, showPreview: { try await uploads.show($0, renderer: renderer) },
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
        editing.generationModel.profile.depth = 4
        editing.generationModel.domeTerrainReach = 4
        editing.generationModel.profile.rim = 0
        editing.generationModel.profile.bulge = 0
        editing.generationModel.profile.soil = 1
        editing.generationModel.profile.clearance = 1
        await editing.refreshStatus()
        editing.select(source.bounds)
        await editing.waitForSelection()
        await editing.previewWork.wait()
        _ = await renderer.retain(retained, revision: 2)
        let packets = try await packets()
        _ = try await renderer.install(packets, documentRevision: 0)
    }

    func generate(_ generator: StructureGenerator) async throws {
        editing.generateStructure(generator)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.hasGenerationPreview)
        XCTAssertTrue(editing.canApplyPreview, editing.previewDetail)
        let extent = try XCTUnwrap(editing.preview?.extent)
        retained.formUnion(extent.columns)
        _ = await scene.renderer.retain(retained, revision: 3)
    }

    func packets() async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        let currentBounds = await editing.document.bounds
        let coverage = Set(try XCTUnwrap(currentBounds).columns)
        for address in retained {
            if let column = try await editing.document.column(address) {
                columns[address] = column
            } else {
                guard !coverage.contains(address) else { throw WorldError.invalid("Missing column inside the structure") }
                columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
            }
        }
        let original = Set(source.bounds.columns)
        let addresses = columns.keys.sorted { a, b in
            original.contains(a) == original.contains(b) ? a < b : original.contains(a)
        }
        return try addresses.map { address in
            TerrainMesher.build(try XCTUnwrap(columns[address]), neighbors: columns, materials: scene.materials)
        }
    }

    func installCurrent() async throws {
        let revision = await editing.document.revision
        let packets = try await packets()
        _ = try await scene.renderer.install(packets, documentRevision: revision)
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
