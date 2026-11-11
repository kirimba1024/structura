import Analysis
import Assets
import Formats
import Meshing
import Metal
import RenderStyle
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class PortalRenderingTests: XCTestCase {
    private let side = 128
    private let eye = SIMD3<Float>(0.5, 2.5, 2)
    private let center = SIMD3<Float>(0.5, 0.5625, 0.5)

    func testPortalSurfacesUseTheSameGeometryForModelsMapsAndBlockDisplays() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        for (name, count) in [("end_portal", 2), ("end_gateway", 6)] {
            let value = clipboard(name)
            let mesh = try SurfaceMesh.build(value, materials: materials)
            XCTAssertEqual(mesh.faces.count, count, name)
            XCTAssertTrue(mesh.limitations.isEmpty, name)
            let model = try SelectionModel.build(mesh, materials: materials)
            XCTAssertTrue(model.hasAnimatedTextures, name)
            let layer = try XCTUnwrap(materials.layers[PortalResources.textureName(for: "minecraft:" + name)])
            XCTAssertTrue(mesh.faces.allSatisfy { $0.texture == Int(layer) }, name)
            if name == "end_portal" {
                XCTAssertEqual(Set(mesh.faces.flatMap { $0.points.map(\.y) }), [0.375, 0.75])
            }
            let raster = try OrthographicRaster.tile(mesh, materials: materials, projection: .top, side: 32)
            XCTAssertTrue(stride(from: 3, to: raster.pixels.count, by: 4).allSatisfy { raster.pixels[$0] == 255 }, name)
            let node: NBT = .compound([
                "id": .string("minecraft:block_display"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                "block_state": .compound(["Name": .string("minecraft:" + name)]), "Foreign": .long(9_007_199_254_740_993),
            ])
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
            let display = try XCTUnwrap(EntityItems(library: objects, materials: materials).quads(entity))
            XCTAssertEqual(display.count, count, name)
            XCTAssertTrue(display.allSatisfy(\.valid), name)
            XCTAssertEqual(entity.data, node)
        }
    }

    func testPortalModelsUseClientPixelsAndPauseFreezesTheirAnimation() async throws {
        let materials = try TestResources.java1211Materials()
        let portals = try XCTUnwrap(materials.portals)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try target(device)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        for name in ["end_portal", "end_gateway"] {
            let model = try await renderer.prepareModel(SelectionModel.build(clipboard(name), materials: materials))
            let paused = await renderModel(renderer, model: model, texture: texture, time: 0, animated: false)
            let later = await renderModel(renderer, model: model, texture: texture, time: 300, animated: false)
            XCTAssertEqual(paused, later, name)
            let moving = await renderModel(renderer, model: model, texture: texture, time: 300, animated: true)
            XCTAssertNotEqual(paused, moving, name)
            let pixel = side / 2
            let uv = SIMD2((Float(pixel) + 0.5) / Float(side), 1 - (Float(pixel) + 0.5) / Float(side))
            let expected = portals.color(at: uv, layers: name == "end_gateway" ? RenderGatewayLayers : RenderPortalLayers)
            let offset = (pixel + pixel * side) * 4
            for channel in 0..<3 {
                let actual = Float(paused[offset + 2 - channel]) / 255
                let linear = actual <= 0.04045 ? actual / 12.92 : pow((actual + 0.055) / 1.055, 2.4)
                XCTAssertEqual(linear, expected[channel], accuracy: 0.02, name + " channel \(channel)")
            }
            try snapshot(paused, name: name + "-paused")
            try snapshot(moving, name: name + "-animated")
        }
        await renderer.finish()
    }

    func testCommittedPortalPreviewKeepsTheTerrainBrightnessAtNight() async throws {
        let materials = try TestResources.java1211Materials()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try target(device)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let value = clipboard("end_portal")
        let columns = try ClipboardColumns.build(value)
        let column = try XCTUnwrap(columns.values.first)
        let packet = TerrainMesher.build(column, neighbors: [:], materials: materials)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install([packet], documentRevision: 0)
        let camera = CameraSnapshot(position: SIMD3<Double>(eye), forward: simd_normalize(center - eye), aspect: 1, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.time = 0
        frame.view.animatedTextures = false
        frame.view.dayTime = 18000
        let terrain = await renderScene(renderer, frame: frame)
        let geometry = try PreviewBlocks.build(changed: [.zero], columns: columns, origin: .zero, materials: materials, check: {})
        let preview = try await renderer.preparePreview(geometry)
        await renderer.commitPreview(try XCTUnwrap(preview), revision: 1, addresses: [column.address])
        let committed = await renderScene(renderer, frame: frame)
        _ = try await renderer.install([packet], documentRevision: 1)
        let installed = await renderScene(renderer, frame: frame)
        for y in (side / 2 - 4)...(side / 2 + 4) {
            for x in (side / 2 - 4)...(side / 2 + 4) {
                let offset = (x + y * side) * 4
                XCTAssertEqual(Array(terrain[offset..<offset + 4]), Array(committed[offset..<offset + 4]), "Preview at \(x),\(y)")
                XCTAssertEqual(Array(terrain[offset..<offset + 4]), Array(installed[offset..<offset + 4]), "Installed at \(x),\(y)")
            }
        }
        try snapshot(terrain, name: "portal-terrain-night")
        try snapshot(committed, name: "portal-committed-preview-night")
        await renderer.finish()
    }

    private func clipboard(_ name: String) -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.init(name: "minecraft:" + name, properties: [:])], indices: [0], objects: [])
    }

    private func target(_ device: any MTLDevice) throws -> any MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: side, height: side, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func pixels(_ texture: any MTLTexture) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        texture.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
        return pixels
    }

    private func renderModel(_ renderer: MetalRenderer, model: RenderModel, texture: any MTLTexture, time: Double, animated: Bool) async -> [UInt8] {
        let frame = ModelFrame(texture: texture, eye: eye, center: center, aspect: 1, animatedTextures: animated, time: time)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task { await renderer.drawModel(frame, model: model, completion: { done.resume() }) }
        }
        return pixels(texture)
    }

    private func renderScene(_ renderer: MetalRenderer, frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        return pixels(frame.texture)
    }

    private func snapshot(_ pixels: [UInt8], name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        var rgba = pixels
        for index in stride(from: 0, to: rgba.count, by: 4) { rgba.swapAt(index, index + 2) }
        try ExportImages.png(rgba, width: side, height: side).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }
}
