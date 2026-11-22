import Analysis
import Assets
import CryptoKit
import Document
import Foundation
import Meshing
import Metal
import Rendering
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class ReportedEraseLightingTests: XCTestCase {
    func testReadOnlyReportedGroundReceivesLightAfterErase() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_WORLD_REPLAY"] else {
            throw XCTSkip("Explicit read-only replay of the reported world")
        }
        let world = URL(fileURLWithPath: path)
        let point = BlockPosition(x: -196, y: 63, z: 383)
        let prepared = try await Task.detached {
            let materials = try MaterialLibrary.load(from: MinecraftClient.jar("26.3"))
            let file = world.appendingPathComponent("region/r.-1.0.mca")
            let hash = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe)).description
            let reader = AnvilReader(world: world)
            var columns: [ColumnAddress: ChunkColumn] = [:]
            for address in [point.column] + point.column.neighbors {
                guard let column = try reader.read(address) else { throw WorldError.invalid("The reported Erase context is unavailable: \(address)") }
                columns[address] = column
            }
            return (materials, columns, file, hash)
        }.value
        let originals = prepared.1
        XCTAssertEqual(originals[point.column]?.savedLight(x: point.x, y: point.y, z: point.z), 0)
        let document = WorldDocument(world: world) { address in
            originals[address].map { DocumentSource(column: $0, digest: Data([1])) }
        }
        let edit = RegionEdit(selection: .init(point + SIMD3(repeating: -4), point + SIMD3(repeating: 4)), state: .air, shape: .ellipsoid)
        let result = try await document.prepareEdit([edit], label: "Erase", context: Set(originals.keys))
        XCTAssertEqual(result.after[point.column]?.savedLight(x: point.x, y: point.y, z: point.z), 0xf0)
        XCTAssertEqual(result.after[point.column]?.savedLight(x: point.x, y: point.y - 3, z: point.z), 0xf0)
        let content = try await Task.detached {
            let after = result.after.keys.sorted().map { TerrainMesher.build(result.after[$0]!, neighbors: result.after, materials: prepared.0) }
            var stale = result.after
            for address in stale.keys { stale[address]?.light = originals[address]?.light }
            let dark = stale.keys.sorted().map { TerrainMesher.build(stale[$0]!, neighbors: stale, materials: prepared.0) }
            let before = originals.keys.sorted().map { TerrainMesher.build(originals[$0]!, neighbors: originals, materials: prepared.0) }
            var preview = try EditPreview.geometry(EditPreview.groups([edit]), before: result.before, after: result.after, materials: prepared.0)
                .destinationOnly()
            preview.remeshColumns = result.edit.remeshColumns
            let reference = result.after.keys.sorted().map {
                TerrainMesher.build(result.after[$0]!, neighbors: result.after, materials: prepared.0, merge: false)
            }
            return (before, dark, after, preview, reference)
        }.value
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: prepared.0, openedAt: 0)
        _ = await renderer.retain(Set(originals.keys), revision: 1)
        _ = try await renderer.install(content.1, documentRevision: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 640, height: 464, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var camera = FlightCamera()
        camera.position = SIMD3(-199.8, 72, 379)
        camera.yaw = -56.8
        camera.pitch = 42.7
        func pixels(_ preview: RenderPreview? = nil) async throws -> [UInt8] {
            var frame = DrawableFrame(
                texture: texture, camera: .init(position: camera.position, forward: camera.forward, aspect: Float(640) / 464, inputAt: nil), preview: preview)
            frame.time = 0
            frame.effectTime = 0
            frame.dimensionID = "minecraft:overworld"
            frame.view.savedLighting = true
            frame.view.dayTime = 6000
            frame.view.animatedTextures = false
            frame.view.clouds = false
            frame.view.weatherMode = .clear
            frame.view.distanceFog = false
            let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
                Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
            }
            if let error { throw WorldError.invalid(error) }
            var value = [UInt8](repeating: 0, count: 640 * 464 * 4)
            texture.getBytes(&value, bytesPerRow: 640 * 4, from: MTLRegionMake2D(0, 0, 640, 464), mipmapLevel: 0)
            return value
        }
        func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
            stride(from: 0, to: a.count, by: 4).reduce(0) { count, offset in
                count + ((0..<3).contains { abs(Int(a[offset + $0]) - Int(b[offset + $0])) > 8 } ? 1 : 0)
            }
        }
        let dark = try await pixels()
        _ = try await renderer.install(content.2, documentRevision: 1)
        let relit = try await pixels()
        _ = try await renderer.install(content.4, documentRevision: 2)
        let reference = try await pixels()
        let changed = difference(dark, relit)
        XCTAssertGreaterThan(changed, 100)
        _ = try await renderer.install(content.0, documentRevision: 3)
        let ready = try await renderer.preparePreview(content.3)
        let preview = try XCTUnwrap(ready)
        let shown = try await pixels(preview)
        XCTAssertEqual(difference(shown, relit), 0)
        let applied = try await document.apply(result.edit, id: UUID())
        let column = try await document.column(point.column)
        XCTAssertEqual(column?.savedLight(x: point.x, y: point.y, z: point.z), 0xf0)
        _ = try await document.undo(id: UUID())
        let restored = try await document.column(point.column)
        XCTAssertEqual(restored?.light, originals[point.column]?.light)
        _ = try await document.redo(id: UUID())
        let redone = try await document.column(point.column)
        XCTAssertEqual(redone?.light, result.after[point.column]?.light)
        let hash = try await Task.detached { SHA256.hash(data: try Data(contentsOf: prepared.2, options: .mappedIfSafe)).description }.value
        XCTAssertEqual(hash, prepared.3)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_REPORTED_RENDER_CAPTURE"] {
            let directory = URL(fileURLWithPath: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (name, pixels) in [("erase-stale", dark), ("erase-relit", relit), ("erase-preview", shown)] {
                var rgba = pixels
                for offset in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(offset, offset + 2) }
                try ExportImages.png(rgba, width: 640, height: 464).write(to: directory.appendingPathComponent(name + ".png"))
            }
            var mismatches: [[Int]] = []
            for offset in stride(from: 0, to: relit.count, by: 4) where (0..<3).contains(where: { abs(Int(relit[offset + $0]) - Int(shown[offset + $0])) > 8 })
            {
                mismatches.append([offset / 4 % 640, offset / 4 / 640] + (0..<3).map { Int(relit[offset + $0]) } + (0..<3).map { Int(shown[offset + $0]) })
            }
            let report: [String: Any] = [
                "region_sha256": hash, "changed_pixels": changed, "preview_mismatches": difference(shown, relit),
                "changed_blocks": applied?.changedBlocks ?? 0, "columns": originals.count,
                "preview_mismatch_examples": Array(mismatches.prefix(24)),
                "reference_terrain_mismatches": difference(reference, relit),
                "preview_mismatch_bounds": [
                    mismatches.map { $0[0] }.min() ?? 0, mismatches.map { $0[1] }.min() ?? 0,
                    mismatches.map { $0[0] }.max() ?? 0, mismatches.map { $0[1] }.max() ?? 0,
                ],
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]).write(to: directory.appendingPathComponent("erase.json"))
        }
        await renderer.finish()
    }
}
