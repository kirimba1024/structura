import Analysis
import Assets
import Document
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
import simd

@testable import Shell

@MainActor final class GenerationAppearanceTests: XCTestCase {
    func testOffscreenGroundAndDomeStudies() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["TEST_RUNNER_STRUCTURA_GEO07_APPEARANCE"] ?? environment["STRUCTURA_GEO07_APPEARANCE"] else {
            throw XCTSkip("Set STRUCTURA_GEO07_APPEARANCE for a bounded offscreen visual study")
        }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let materials = try TestResources.materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 640, height: 480, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        var records: [[String: Any]] = []
        for name in ["inn", "boat", "long", "courtyard"] {
            let value = try fixture(name)
            let layout = try StructureGeneration.prepare(value)
            let ground = try layout.build(.ground, seed: 17)
            let dome = try layout.build(.dome, seed: 17)
            for (kind, edits) in [
                ("ground", [ground.edit(at: .zero)]), ("dome", [dome.edit(at: .zero)]), ("together", [ground.edit(at: .zero), dome.edit(at: .zero)]),
            ] {
                let source = try StructureSource(value: value, file: URL(fileURLWithPath: "/in-memory/geo07-appearance.nbt"))
                let document = DocumentContent(world: source.file, structure: source, context: DocumentPersistence.structure(source)).document
                for edit in edits { _ = try await document.edit([edit], label: kind, id: UUID()) }
                let currentBounds = await document.bounds
                let bounds = try XCTUnwrap(currentBounds)
                let result = try await document.readSelection(bounds)
                let columns = try ClipboardColumns.build(result, at: bounds.lower)
                let packets = try columns.values.map { column -> TerrainPacket in
                    let packet = TerrainMesher.build(column, neighbors: columns, materials: materials)
                    guard let library = materials.objects else { return packet }
                    return try ObjectMesher(library: library, materials: materials).attach(to: packet, column: column)
                }
                let isolated = AsyncTestCheckpoint(try await renderer.prepareIsolation(packets))
                let center = SIMD3(Double(value.size.x) / 2, Double(value.size.y - layout.profile.depth) / 2, Double(value.size.z) / 2)
                let extents = SIMD3<Float>(
                    Float(value.size.x + layout.profile.margin * 2), Float(value.size.y + layout.profile.depth + 9),
                    Float(value.size.z + layout.profile.margin * 2))
                let views =
                    kind == "ground"
                    ? [("front", SIMD3<Float>(0.85, 0.38, -1)), ("side", SIMD3<Float>(1, 0.05, 0.16)), ("broadside", SIMD3<Float>(0.05, 0.05, -1))]
                    : [("front", SIMD3<Float>(0.85, 0.38, -1))]
                for (view, direction) in views {
                    let forward = -simd_normalize(direction)
                    let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
                    let up = simd_cross(right, forward)
                    let span = max(simd_dot(abs(up), extents), simd_dot(abs(right), extents) / (4.0 / 3.0)) * 1.05
                    let eye = center - SIMD3<Double>(forward) * Double(extents.max() * 2)
                    let camera = CameraSnapshot(position: eye, forward: forward, aspect: 4.0 / 3.0, inputAt: nil, orthographicSpan: span)
                    var frame = DrawableFrame(texture: texture, camera: camera)
                    frame.isolation = bounds
                    frame.isolatedTerrain = isolated.value
                    frame.view.animatedTextures = false
                    frame.time = 0
                    let error: String? = await withCheckedContinuation { done in
                        Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
                    }
                    if let error { throw WorldError.invalid(error) }
                    var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
                    texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
                    for i in stride(from: 0, to: pixels.count, by: 4) { pixels.swapAt(i, i + 2) }
                    let file = name + "-" + kind + "-" + view + ".png"
                    let data = try ExportImages.png(pixels, width: texture.width, height: texture.height)
                    try data.write(to: output.appendingPathComponent(file))
                    records.append(["file": file, "bytes": data.count, "size": [result.size.x, result.size.y, result.size.z]])
                }
            }
        }
        await renderer.finish()
        try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("frames.json"))
    }

    private func fixture(_ name: String) throws -> BlockClipboard {
        if name == "inn" {
            return try StructureFormat.read(TestResources.repositoryURL("fixtures/schematics-structpro/Village/MedivalTown/Stone/[Jdog18]BlueWolfInn.nbt"))
        }
        if name == "boat" {
            return try StructureFormat.read(TestResources.repositoryURL("fixtures/schematics-structpro/Water/[AManofKent]Fishingboat.nbt"))
        }
        let size = name == "long" ? SIMD3(64, 12, 8) : SIMD3(32, 12, 32)
        let palette = try ["air", "stone_bricks", "oak_planks", "glass"].map { try BlockCatalog.resolve($0) }
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        func footprint(_ x: Int, _ z: Int) -> Bool { x >= 0 && z >= 0 && x < size.x && z < size.z && (name == "long" || x < 10 || z < 10) }
        for y in 0..<size.y {
            for z in 0..<size.z {
                for x in 0..<size.x where footprint(x, z) {
                    let wall = !footprint(x - 1, z) || !footprint(x + 1, z) || !footprint(x, z - 1) || !footprint(x, z + 1)
                    if y == 0 {
                        indices[x + z * size.x + y * size.x * size.z] = 1
                    } else if y == size.y - 1 {
                        indices[x + z * size.x + y * size.x * size.z] = 2
                    } else if wall {
                        indices[x + z * size.x + y * size.x * size.z] = (3...5).contains(y) && x % 4 != 0 && z % 4 != 0 ? 3 : 1
                    }
                }
            }
        }
        return BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: indices, objects: [])
    }
}
