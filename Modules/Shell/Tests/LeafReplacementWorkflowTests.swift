import Assets
import Document
import Editing
import Formats
import Foundation
import Inspection
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class LeafReplacementWorkflowTests: XCTestCase {
    func testDarkOakVariantsReplaceWithAirThroughPreviewMeshHoverAndOneUndo() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let states = try [
            "dark_oak_leaves[distance=1,persistent=false,waterlogged=false]", "dark_oak_leaves[distance=4,persistent=true,waterlogged=true]", "stone",
        ].map { try BlockCatalog.resolve("minecraft:" + $0) }
        let value = BlockClipboard(dataVersion: 3955, size: .init(3, 1, 1), palette: states, indices: [0, 1, 2], objects: [])
        var initial = try ClipboardColumns.build(value, at: .init(x: 15, y: 8, z: 8))
        for address in Set(initial.keys.flatMap(\.neighbors)) where initial[address] == nil {
            initial[address] = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        }
        let baseline = initial
        let addresses = Set(initial.keys)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory-leaf-replace/" + UUID().uuidString)) { address in
            baseline[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let target = try texture(device)
        _ = await renderer.retain(addresses, revision: 1)
        let oldPackets = packets(initial, materials: materials)
        _ = try await renderer.install(oldPackets, documentRevision: 0)
        let original = await frame(renderer, target: target)
        let editing = EditingSession(
            document: document, showPreview: { try await renderer.prepareEditorPreview($0) },
            acceptPreview: { render, change, erasing in
                await renderer.commitPreview(render, revision: change.revision, addresses: change.affected, erasing: erasing)
            }
        ) { change in await renderer.invalidate(change.affected, documentRevision: change.revision) }
        editing.exportMaterials = materials
        editing.setApplyImmediately(false)
        let initialMatch = editing.materialModel.replaceMatch
        XCTAssertEqual(initialMatch, .allStates)
        let area = BlockSelection(.init(x: 15, y: 8, z: 8), .init(x: 17, y: 8, z: 8))
        editing.select(area)
        await editing.waitForSelection()
        editing.materialModel.replaceAll = false
        editing.materialModel.replaceIdentifier = "minecraft:dark_oak_leaves"
        editing.materialModel.replacement.blockIdentifier = "minecraft:air"
        let inspection = SceneInspection(waitForUpdate: {})
        inspection.connect(document, materials: materials)
        let ray = BlockRay(origin: .init(13.5, 8.5, 8.5), direction: .init(1, 0, 0))
        inspection.update(ray, entities: false)
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.state, states[0])
        editing.materialModel.replaceMatch = .exactState
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertEqual(editing.materialModel.replaceMatch, .exactState)
        XCTAssertEqual(editing.presentedPreview?.edit?.hasChanges, false)
        XCTAssertFalse(editing.canApplyPreview)
        XCTAssertNil(editing.previewFailure)
        XCTAssertTrue(editing.previewDetail.contains("No blocks would change"))
        editing.apply()
        await editing.waitForAction()
        let untouched = try await document.readSelection(.init(selection: area))
        XCTAssertEqual(untouched.value.state(.zero), states[0])
        let unchangedHistory = await document.history()
        XCTAssertTrue(unchangedHistory.entries.isEmpty)
        editing.cancel()
        await editing.previewWork.wait()
        editing.materialModel.replaceMatch = initialMatch
        editing.proposeReplacement()
        await editing.previewWork.wait()
        XCTAssertTrue(editing.canApplyPreview, editing.previewFailure ?? editing.previewDetail)
        XCTAssertEqual(editing.presentedPreview?.edit?.hasChanges, true)
        let reviewed = try XCTUnwrap(renderer.resolvePreview(editing.presentedPreview?.render))
        XCTAssertEqual(editing.presentedPreview?.inspection?.state(.zero), .air)
        XCTAssertEqual(editing.presentedPreview?.inspection?.state(.init(x: 1, y: 0, z: 0)), .air)
        let preview = await frame(renderer, target: target, preview: reviewed)
        XCTAssertGreaterThan(changed(original, preview), 10, "Review must visibly mark the leaf removal before Apply")
        editing.apply()
        await editing.waitForAction()
        await editing.previewWork.wait()
        let after = try await document.readSelection(.init(selection: area))
        XCTAssertEqual(after.value.state(.zero), .air)
        XCTAssertEqual(after.value.state(.init(x: 1, y: 0, z: 0)), .air)
        XCTAssertEqual(after.value.state(.init(x: 2, y: 0, z: 0)), states[2])
        let history = await document.history()
        XCTAssertEqual(history.entries.count, 1)
        let accepted = await frame(renderer, target: target)
        let finalColumns = try await columns(document, addresses: addresses)
        let finalPackets = packets(finalColumns, materials: materials)
        XCTAssertEqual(finalPackets.reduce(0) { $0 + $1.opaque.count }, 6)
        XCTAssertTrue(finalPackets.allSatisfy { $0.translucent.isEmpty })
        _ = try await renderer.install(finalPackets, documentRevision: await document.revision)
        let final = await frame(renderer, target: target)
        XCTAssertEqual(changed(accepted, final), 0, "Accepted Air removal must survive exact terrain installation")
        let stale = try await renderer.install(oldPackets, documentRevision: 0)
        XCTAssertNil(stale)
        inspection.update(ray, entities: false)
        await inspection.waitUntilIdle()
        XCTAssertEqual(inspection.state, states[2])
        editing.undo()
        await editing.waitForAction()
        let undone = try await document.readSelection(.init(selection: area))
        for x in 0..<3 { XCTAssertEqual(undone.value.state(.init(x: x, y: 0, z: 0)), states[x]) }
        _ = try await renderer.install(
            packets(try await columns(document, addresses: addresses), materials: materials), documentRevision: await document.revision)
        let restored = await frame(renderer, target: target)
        XCTAssertEqual(changed(original, restored), 0)
        editing.redo()
        await editing.waitForAction()
        _ = try await renderer.install(
            packets(try await columns(document, addresses: addresses), materials: materials), documentRevision: await document.revision)
        let redone = await frame(renderer, target: target)
        XCTAssertEqual(changed(final, redone), 0)
        inspection.clear()
        await editing.finish()
        await renderer.finish()
    }

    private func columns(_ document: WorldDocument, addresses: Set<ColumnAddress>) async throws -> [ColumnAddress: ChunkColumn] {
        var result: [ColumnAddress: ChunkColumn] = [:]
        for address in addresses { result[address] = try await document.column(address) }
        return result
    }

    private func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) -> [TerrainPacket] {
        columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
    }

    private func texture(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 240, height: 180, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func frame(_ renderer: MetalRenderer, target: any MTLTexture, preview: RenderPreview? = nil) async -> [UInt8] {
        let eye = SIMD3<Double>(13, 10, 3)
        let center = SIMD3<Double>(16.5, 8.5, 8.5)
        let camera = CameraSnapshot(position: eye, forward: SIMD3<Float>(simd_normalize(center - eye)), aspect: 4 / 3, inputAt: nil)
        var frame = DrawableFrame(texture: target, camera: camera, preview: preview)
        frame.time = 0
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.animatedTextures = false
        frame.view.weatherMode = .clear
        frame.view.clouds = false
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        var result = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&result, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return result
    }

    private func changed(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).filter { index in (0..<3).contains { abs(Int(a[index + $0]) - Int(b[index + $0])) > 8 } }.count
    }
}
