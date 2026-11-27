import Assets
import Document
import Formats
import Meshing
import Metal
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

final class PreviewShadingContinuityTests: XCTestCase {
    func testFaceShadingAndAmbientSwitchImmediatelyThroughPaintApplyMeshAndUndo() async throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: 8, y: 4, z: 8)
        let stone = try BlockCatalog.resolve("stone")
        let inputs = MeshColumnsFixture.columns([point + SIMD3(1, 1, 0): stone, point + SIMD3(1, 0, 1): stone], around: point) { _ in 0xff }
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/preview-shading-" + UUID().uuidString)) { address in
            inputs[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let edit = RegionEdit(selection: BlockSelection(point, point), state: stone)
        let prepared = try await document.prepareEdit([edit], label: "Place stone", context: Set(inputs.keys))
        var geometry = try EditPreview.geometry(EditPreview.groups([edit]), before: prepared.before, after: prepared.after, materials: materials)
            .destinationOnly()
        geometry.remeshColumns = prepared.edit.remeshColumns
        XCTAssertTrue(geometry.vertices.contains { $0.shade == 0.75 && $0.ambient > 0 })
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let focus = point.vector + SIMD3(0.5, 0.5, 0.5)
        let camera = CameraSnapshot(position: focus + SIMD3(4, 0, 0), forward: SIMD3(-1, 0, 0), aspect: 1, inputAt: nil, orthographicSpan: 0.8)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.savedLighting = false
        frame.view.distanceFog = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        let options = [(true, true), (false, true), (true, false), (false, false)]
        do {
            let retained = Set(inputs.keys)
            _ = await renderer.retain(retained, revision: 1)
            _ = await reference.retain(retained, revision: 1)
            _ = try await renderer.install(packets(prepared.before, materials: materials), documentRevision: 0)
            _ = try await reference.install(packets(prepared.after, materials: materials), documentRevision: 1)
            let ready = try await renderer.preparePreview(geometry)
            let preview = try XCTUnwrap(ready)
            var original: [[UInt8]] = []
            var expected: [[UInt8]] = []
            for (shading, ambient) in options {
                frame.view.faceShading = shading
                frame.view.ambientOcclusion = ambient
                original.append(try await pixels(renderer, frame))
                let target = try await pixels(reference, frame)
                expected.append(target)
                var shown = frame
                shown.preview = preview
                let image = try await pixels(renderer, shown)
                assertImage(image, target)
            }
            XCTAssertNotEqual(expected[0], expected[1], "Face shading did not change the visible side")
            XCTAssertNotEqual(expected[0], expected[2], "AO did not change the visible corners")
            XCTAssertNotEqual(expected[1], expected[3], "AO depends on face shading")
            XCTAssertNotEqual(expected[2], expected[3], "Face shading depends on AO")
            let applied = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(applied)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected)
            for (index, option) in options.enumerated() {
                frame.view.faceShading = option.0
                frame.view.ambientOcclusion = option.1
                let accepted = try await pixels(renderer, frame)
                assertImage(accepted, expected[index])
            }
            _ = try await renderer.install(packets(prepared.after, materials: materials), documentRevision: change.revision)
            for (index, option) in options.enumerated() {
                frame.view.faceShading = option.0
                frame.view.ambientOcclusion = option.1
                let installed = try await pixels(renderer, frame)
                assertImage(installed, expected[index])
            }
            let undo = try await document.undo(id: UUID())
            var restored: [ColumnAddress: ChunkColumn] = [:]
            for address in inputs.keys { restored[address] = try await document.column(address) }
            await renderer.invalidate(undo.affected, documentRevision: undo.revision)
            _ = try await renderer.install(packets(restored, materials: materials), documentRevision: undo.revision)
            for (index, option) in options.enumerated() {
                frame.view.faceShading = option.0
                frame.view.ambientOcclusion = option.1
                let undone = try await pixels(renderer, frame)
                assertImage(undone, original[index])
            }
        } catch {
            await renderer.finish()
            await reference.finish()
            throw error
        }
        await renderer.finish()
        await reference.finish()
    }

    private func packets(_ columns: [ColumnAddress: ChunkColumn], materials: MaterialLibrary) -> [TerrainPacket] {
        columns.keys.sorted().map { TerrainMesher.build(columns[$0]!, neighbors: columns, materials: materials) }
    }

    private func assertImage(_ actual: [UInt8], _ expected: [UInt8], file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        let largest = zip(actual, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0
        XCTAssertLessThanOrEqual(largest, 1, "Preview changed the image by more than one output level", file: file, line: line)
    }

    private func pixels(_ renderer: MetalRenderer, _ frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        var bytes = [UInt8](repeating: 0, count: frame.texture.width * frame.texture.height * 4)
        frame.texture.getBytes(
            &bytes, bytesPerRow: frame.texture.width * 4,
            from: MTLRegionMake2D(0, 0, frame.texture.width, frame.texture.height), mipmapLevel: 0)
        return bytes
    }
}
