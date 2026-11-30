import Assets
import Document
import Formats
import Foundation
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class EntityBudgetPreviewContinuityTests: XCTestCase {
    func testShrinkingAnEarlierDisplayShowsTheNewlyAdmittedUnchangedCreatureInPreview() async throws {
        try await verify(growing: false)
    }

    func testGrowingAnEarlierDisplayHidesTheNewlyExcludedUnchangedCreatureInPreview() async throws {
        try await verify(growing: true)
    }

    func testProjectedMoveKeepsTheDenseSceneThroughPreviewApplyAndHistory() async throws {
        try await verify(growing: false, moving: true)
    }

    private func verify(growing: Bool, moving: Bool = false) async throws {
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let owner = ColumnAddress(x: 0, z: 0)
        let columns = try EntityBudgetFixture.columns(long: !growing && !moving)
        let inputs = columns
        let original = try XCTUnwrap(columns[owner]?.entities[moving ? 10 : 9])
        let pig = try XCTUnwrap(columns[owner]?.entities.last)
        let pigKey = try EntityTree.renderKey(pig)
        let nodes =
            moving
            ? try EntityTree.translated([original.data], by: SIMD3(1, 0, 0), dataVersion: 3955, scope: .entity)
            : [display(9, count: growing ? 4096 : 1)]
        let changed = try XCTUnwrap(WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: owner).first)
        let plan = EntityTransformPlan(before: original, after: changed, label: moving ? "Move entity" : "Edit display text")
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/budget-transition-" + UUID().uuidString)) { address in
            inputs[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let preparation = try await document.prepareEdit(plan.edits(), label: plan.label, context: Set(inputs.keys))
        XCTAssertEqual(preparation.before[owner]?.entities.count, 11)
        XCTAssertEqual(preparation.after[owner]?.entities.count, 11)
        let beforePig = try XCTUnwrap(preparation.before[owner]?.entities.last)
        let afterPig = try XCTUnwrap(preparation.after[owner]?.entities.last)
        XCTAssertEqual(afterPig.data, moving ? plan.after.data : beforePig.data)
        XCTAssertEqual(beforePig.data["ForeignLong"], afterPig.data["ForeignLong"])
        XCTAssertEqual(beforePig.data["ForeignEmpty"], afterPig.data["ForeignEmpty"])
        XCTAssertEqual(beforePig.vehicle, afterPig.vehicle)
        XCTAssertEqual(beforePig.version, afterPig.version)
        XCTAssertEqual(try beforePig.containerColumn ?? EntityTree.block(beforePig.data).column, owner)
        XCTAssertEqual(try afterPig.containerColumn ?? EntityTree.block(afterPig.data).column, owner)
        let built = try await Task.detached {
            var reuse = EntityPreview.Reuse()
            if moving {
                var warm = preparation.before
                let nodes = try EntityTree.translated([original.data], by: SIMD3(0.25, 0, 0), dataVersion: 3955, scope: .entity)
                warm[owner]?.entities[10] = try XCTUnwrap(WorldEntity.read(.list(type: 10, nodes), dataVersion: 3955, containerColumn: owner).first)
                _ = try EntityPreview.prepared(
                    before: preparation.before, after: warm, origin: .zero, materials: materials, showsRemovals: false, reuse: &reuse)
            }
            let started = ProcessInfo.processInfo.systemUptime
            var geometry = try EntityPreview.prepared(
                before: preparation.before, after: preparation.after, origin: try EntityTree.block(plan.after.data),
                materials: materials, inspected: plan.after, showsRemovals: false, reuse: &reuse
            ).geometry.destinationOnly()
            let preparedMicroseconds = Int((ProcessInfo.processInfo.systemUptime - started) * 1_000_000)
            geometry.remeshColumns = preparation.edit.remeshColumns
            let legacyStarted = ProcessInfo.processInfo.systemUptime
            var legacy = try EntityPreview.build(before: plan.before, after: plan.after, materials: materials, columns: preparation.after).geometry
                .destinationOnly()
            let legacyMicroseconds = Int((ProcessInfo.processInfo.systemUptime - legacyStarted) * 1_000_000)
            legacy.remeshColumns = geometry.remeshColumns
            return (
                try Self.packets(preparation.before, materials: materials), try Self.packets(preparation.after, materials: materials), geometry, legacy,
                preparedMicroseconds, legacyMicroseconds, reuse.baseBuilds, reuse.columnBuilds, reuse.fastUpdates
            )
        }.value
        let old = try XCTUnwrap(built.0.first { $0.address == owner })
        let new = try XCTUnwrap(built.1.first { $0.address == owner })
        let finalPigKey = moving ? try EntityTree.renderKey(plan.after) : pigKey
        XCTAssertEqual(old.entityRanges.contains { $0.key == pigKey }, moving || growing)
        XCTAssertEqual(new.entityRanges.contains { $0.key == finalPigKey }, moving || !growing)
        XCTAssertEqual(old.entityRanges.count, moving || growing ? 11 : 9)
        XCTAssertEqual(new.entityRanges.count, moving ? 11 : growing ? 9 : 11)
        XCTAssertTrue(built.2.replacedEntities.contains(pigKey))
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0, diagnostics: .off)
        do {
            _ = await renderer.retain(Set(inputs.keys), revision: 1)
            _ = await reference.retain(Set(inputs.keys), revision: 1)
            _ = try await renderer.install(built.0, documentRevision: 0)
            _ = try await reference.install(built.1, documentRevision: 0)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let focus = SIMD3<Double>(8.5, 2.5, 8.5)
            let eye = focus + SIMD3(5, 3, 5)
            let camera = CameraSnapshot(
                position: eye, forward: simd_normalize(SIMD3<Float>(focus - eye)), aspect: 1, inputAt: nil, orthographicSpan: 5)
            var frame = DrawableFrame(texture: texture, camera: camera)
            frame.time = 0
            frame.view.savedLighting = false
            frame.view.animatedTextures = false
            frame.view.weatherMode = .clear
            frame.view.clouds = false
            frame.view.distanceFog = false
            let originalFrame = try await pixels(renderer, frame)
            let expected = try await pixels(reference, frame)
            let visibleChange = difference(originalFrame, expected)
            XCTAssertGreaterThan(visibleChange, 0)
            let preparedPreview = try await renderer.preparePreview(built.2)
            let preview = try XCTUnwrap(preparedPreview)
            var shown = frame
            shown.preview = preview
            let exact = difference(try await pixels(renderer, shown), expected)
            let preparedControl = try await renderer.preparePreview(built.3)
            shown.preview = try XCTUnwrap(preparedControl)
            let legacyDifference = difference(try await pixels(renderer, shown), expected)
            let cancelled = difference(try await pixels(renderer, frame), originalFrame)
            let applied = try await document.apply(preparation.edit, id: UUID())
            let change = try XCTUnwrap(applied)
            XCTAssertEqual(change.commandID, preparation.edit.identifier)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected)
            let accepted = difference(try await pixels(renderer, frame), expected)
            let pending = await renderer.pendingPreviewBounds
            _ = try await reference.install(built.0, documentRevision: 0)
            await reference.invalidate(change.affected, documentRevision: change.revision)
            await reference.commitPreview(try XCTUnwrap(preparedControl), revision: change.revision, addresses: change.affected)
            let acceptedLegacy = difference(try await pixels(reference, frame), expected)
            _ = try await renderer.install([new], documentRevision: change.revision)
            let partial = difference(try await pixels(renderer, frame), expected)
            _ = try await renderer.install(built.1.filter { $0.address != owner }, documentRevision: change.revision)
            let installed = difference(try await pixels(renderer, frame), expected)
            let remaining = await renderer.pendingPreviewBounds
            XCTAssertTrue(remaining.isEmpty)
            let undo = try await document.undo(id: UUID())
            let undone = try await packets(document, addresses: Set(inputs.keys), materials: materials)
            await renderer.invalidate(undo.affected, documentRevision: undo.revision)
            _ = try await renderer.install(undone, documentRevision: undo.revision)
            let undoDifference = difference(try await pixels(renderer, frame), originalFrame)
            let redo = try await document.redo(id: UUID())
            let redone = try await packets(document, addresses: Set(inputs.keys), materials: materials)
            await renderer.invalidate(redo.affected, documentRevision: redo.revision)
            _ = try await renderer.install(redone, documentRevision: redo.revision)
            let redoDifference = difference(try await pixels(renderer, frame), expected)
            let saved = try await document.column(owner)
            XCTAssertEqual(saved?.entities.count, 11)
            XCTAssertEqual(saved?.entities.last?.data, moving ? plan.after.data : pig.data)
            let history = await document.history()
            XCTAssertEqual(history.entries.count, 1)
            try record(
                moving ? "move" : growing ? "grow" : "shrink",
                [
                    "visible_change_pixels": visibleChange, "exact_pixels": exact, "legacy_pixels": legacyDifference,
                    "cancel_pixels": cancelled, "accepted_pixels": accepted, "accepted_legacy_pixels": acceptedLegacy,
                    "partial_install_pixels": partial, "accepted_block_bounds": pending.count,
                    "installed_pixels": installed, "undo_pixels": undoDifference, "redo_pixels": redoDifference,
                    "before_visible_entities": old.entityRanges.count, "after_visible_entities": new.entityRanges.count,
                    "before_object_quads": old.objects.count, "after_object_quads": new.objects.count,
                    "preview_faces": built.2.vertices.count / 6, "gpu_frames": 11,
                    "prepared_mesh_microseconds": built.4, "legacy_mesh_microseconds": built.5,
                    "base_builds": built.6, "full_after_builds": built.7, "fast_updates": built.8,
                ])
            XCTAssertEqual(legacyDifference, moving ? 0 : visibleChange)
            XCTAssertEqual(acceptedLegacy, moving ? 0 : visibleChange)
            if moving {
                XCTAssertEqual(built.6, 1)
                XCTAssertEqual(built.7, 0)
                XCTAssertEqual(built.8, 2)
            }
            XCTAssertEqual(cancelled, 0)
            XCTAssertEqual(partial, 0)
            XCTAssertEqual(installed, 0)
            XCTAssertEqual(undoDifference, 0)
            XCTAssertEqual(redoDifference, 0)
            XCTAssertEqual(exact, 0, "Preview must include the whole-column admission change of the unchanged pig")
            XCTAssertEqual(accepted, 0, "Accepted Preview must match the newly admitted whole-column entity set")
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    private func display(_ index: Int, count: Int) -> NBT { EntityBudgetFixture.display(index, count: count) }

    private nonisolated static func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) throws -> [TerrainPacket] {
        let models = try XCTUnwrap(materials.objects)
        return try columns.keys.sorted().map { address in
            let column = columns[address]!
            return try ObjectMesher(library: models, materials: materials).attach(
                to: TerrainMesher.build(column, neighbors: columns, materials: materials), column: column, neighbors: columns)
        }
    }

    private func packets(_ document: WorldDocument, addresses: Set<ColumnAddress>, materials: MaterialLibrary) async throws -> [TerrainPacket] {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses { columns[address] = try await document.column(address) }
        return try await Task.detached { [columns] in try Self.packets(columns, materials: materials) }.value
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var bytes = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(&bytes, bytesPerRow: frame.texture.width * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: min(a.count, b.count), by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }

    private func record(_ key: String, _ values: [String: Int]) throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("build/dev/entity-budget-preview-verification.json")
        var result: [String: [String: Int]] = [:]
        if let data = try? Data(contentsOf: url) { result = try JSONDecoder().decode([String: [String: Int]].self, from: data) }
        result[key] = values
        try JSONEncoder().encode(result).write(to: url, options: .atomic)
    }
}
