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

@MainActor final class EraseIceLightingTests: XCTestCase {
    func testExposedNativeIceKeepsItsSavedLightAcrossPreviewAcceptanceAndSectionAndChunkSeams() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let removed = BlockPosition(x: 15, y: 16, z: 8)
        let ice = BlockState(name: "minecraft:ice", properties: [:])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let addresses = Set([removed.column] + removed.column.neighbors)
        let rendered = Set([removed.column, removed.column.offset(1, 0)])
        for sky in [UInt8(0xff), 0x00] {
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for address in addresses {
                var lower = [UInt16](repeating: 0, count: 4096)
                var upper = [UInt16](repeating: 0, count: 4096)
                for point in [BlockPosition(x: 15, y: 15, z: 8), .init(x: 16, y: 15, z: 8)] where point.column == address { lower[point.index] = 1 }
                if removed.column == address { upper[removed.index] = 2 }
                let light = Dictionary(
                    uniqueKeysWithValues: (-1...2).map { y in
                        (y, SavedLightSection(sky: Data(repeating: sky, count: 2048), block: Data(repeating: 0, count: 2048)))
                    })
                columns[address] = ChunkColumn(
                    address: address, dataVersion: 3955,
                    sections: [
                        0: SectionPage(y: 0, palette: [.air, ice, stone], indices: lower),
                        1: SectionPage(y: 1, palette: [.air, ice, stone], indices: upper),
                    ],
                    sourceBytes: 0, fingerprint: 0, light: light)
            }
            let originals = columns
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/erase-ice-" + UUID().uuidString)) {
                originals[$0].map { DocumentSource(column: $0, digest: Data([1])) }
            }
            let edit = RegionEdit(selection: BlockSelection(removed, removed), state: .air)
            let prepared = try await document.prepareEdit([edit], label: "Erase", context: addresses)
            for address in rendered {
                XCTAssertEqual(prepared.after[address]?.light, originals[address]?.light)
            }
            let groups = try EditPreview.groups([edit])
            let result = try await Task.detached {
                var geometry = try EditPreview.geometry(groups, before: prepared.before, after: prepared.after, materials: materials).destinationOnly()
                geometry.remeshColumns = prepared.edit.remeshColumns
                return geometry
            }.value
            let beforePackets = try await Task.detached {
                try rendered.sorted().map { address in
                    TerrainMesher.build(try XCTUnwrap(originals[address]), neighbors: originals, materials: materials, merge: false)
                }
            }.value
            let after = prepared.after
            let afterPackets = try await Task.detached {
                try rendered.sorted().map { address in
                    TerrainMesher.build(try XCTUnwrap(after[address]), neighbors: after, materials: materials, merge: false)
                }
            }.value
            XCTAssertTrue(beforePackets.allSatisfy { !$0.missingSavedLight })
            XCTAssertTrue(afterPackets.allSatisfy { !$0.missingSavedLight })
            let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            let reference = try MetalRenderer(device: device, materials: materials, openedAt: 0)
            _ = await renderer.retain(rendered, revision: 1)
            _ = await reference.retain(rendered, revision: 1)
            _ = try await renderer.install(beforePackets, documentRevision: 0)
            _ = try await reference.install(afterPackets, documentRevision: 1)
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 96, height: 96, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            let ready = try await renderer.preparePreview(result)
            let preview = try XCTUnwrap(ready)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let original = await pixels(renderer, texture: texture, reference: path)
                if sky != 0 { XCTAssertGreaterThan(difference(original, expected), 8) }
                let shown = await pixels(renderer, texture: texture, reference: path, preview: preview)
                XCTAssertEqual(difference(shown, expected), 0, "Preview sky=\(sky), reference=\(path)")
            }
            let accepted = try await document.apply(prepared.edit, id: UUID())
            let change = try XCTUnwrap(accepted)
            await renderer.invalidate(change.affected, documentRevision: change.revision)
            await renderer.commitPreview(preview, revision: change.revision, addresses: change.affected)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let pending = await pixels(renderer, texture: texture, reference: path)
                XCTAssertEqual(difference(pending, expected), 0, "Accepted sky=\(sky), reference=\(path)")
            }
            _ = try await renderer.install(afterPackets, documentRevision: change.revision)
            for path in [false, true] {
                let expected = await pixels(reference, texture: texture, reference: path)
                let installed = await pixels(renderer, texture: texture, reference: path)
                XCTAssertEqual(difference(installed, expected), 0, "Installed sky=\(sky), reference=\(path)")
            }
            let status = await document.history()
            XCTAssertEqual(status.entries.count, 1)
            XCTAssertEqual(status.cursor, 1)
            await renderer.finish()
            await reference.finish()
        }
    }

    private func pixels(_ renderer: MetalRenderer, texture: any MTLTexture, reference: Bool, preview: RenderPreview? = nil) async -> [UInt8] {
        let camera = CameraSnapshot(position: SIMD3(16, 21, 8.5), forward: simd_normalize(SIMD3(0, -1, 0.001)), aspect: 1, inputAt: nil, orthographicSpan: 4)
        var frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        frame.time = 0
        frame.effectTime = 0
        frame.dimensionID = "minecraft:overworld"
        frame.referenceTerrain = reference
        frame.view.savedLighting = true
        frame.view.dayTime = 6000
        frame.view.animatedTextures = false
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.view.distanceFog = false
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        XCTAssertNil(error)
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }

    private func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
        stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
            count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
        }
    }
}
