import Assets
import Meshing
import Metal
import RenderStyle
import Voxel
import WorldModel
import XCTest

@testable import Rendering

final class EntityOutlineRenderingTests: XCTestCase {
    private struct Fixture {
        let renderer: MetalRenderer
        let materials: MaterialLibrary
        let origin = BlockPosition(x: 8, y: 8, z: 8)

        init() throws {
            let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
            let pixels = [UInt8](repeating: 220, count: 16 * 16 * 4)
            var cutout = pixels
            var solid = pixels
            for index in 0..<(16 * 16) {
                solid[index * 4 + 3] = 255
                cutout[index * 4 + 3] = (4..<12).contains(index % 16) ? 0 : 255
            }
            materials = MaterialLibrary(
                textures: [TexturePixels(name: "stone", rgba: solid), TexturePixels(name: "cutout", rgba: cutout)], layers: ["stone": 0, "cutout": 1])
            renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        }

        func frame(scale: Int = 1, forward: SIMD3<Float> = .init(0, 0, 1)) throws -> DrawableFrame {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 160 * scale, height: 120 * scale, mipmapped: false)
            descriptor.storageMode = .shared
            descriptor.usage = [.renderTarget, .shaderRead]
            let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
            let camera = CameraSnapshot(
                position: origin.vector - SIMD3<Double>(forward) * 16, forward: forward, aspect: 4.0 / 3, inputAt: nil, orthographicSpan: 6)
            var frame = DrawableFrame(texture: target, camera: camera)
            frame.pixelScale = Float(scale)
            frame.time = 0
            frame.view.animatedTextures = false
            return frame
        }

        func shape(_ faces: [SurfaceFace]) throws -> EntityShape {
            try XCTUnwrap(EntityShape.build(SurfaceMesh(faces: faces, limitations: []), origin: origin.vector))
        }

        func preview(_ faces: [SurfaceFace]) async throws -> RenderPreview? {
            let source = try EntityPreview.surfaceVertices(faces[...])
            return try await renderer.preparePreview(
                PreviewGeometry(vertices: source.vertices, origin: origin, changedCells: 0, billboards: source.billboards))
        }

        func pixels(_ frame: DrawableFrame) async throws -> [UInt8] {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                Task {
                    await renderer.draw(frame) { _, failure in
                        if let failure {
                            continuation.resume(throwing: WorldError.invalid(failure))
                        } else {
                            continuation.resume()
                        }
                    }
                }
            }
            let width = frame.texture.width
            let height = frame.texture.height
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            frame.texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            return pixels
        }
    }

    func testSelectionMarksTheUnionWithOpenGapsAcrossScaleWallAndMove() async throws {
        let fixture = try Fixture()
        let faces = [
            face(-1.5...1.5, -0.1...1.25), face(-1.25 ... -0.3, -1.6...0.25, z: 0.2), face(0.3...1.25, -1.6...0.25, z: 0.2),
            face(-0.6...0.3, 0.3...0.85, z: -0.25),
        ]
        let neighbor = face(2.5...3.25, -1...1)
        let selected = try fixture.shape(faces)
        let preview = try await fixture.preview(faces + [neighbor])
        for scale in [1, 2] {
            var frame = try fixture.frame(scale: scale)
            frame.preview = preview
            let before = try await fixture.pixels(frame)
            frame.auras = [EntityAura(shape: selected, selected: true)]
            let outlined = try await fixture.pixels(frame)
            let width = frame.texture.width
            XCTAssertTrue(isYellow(pixel(outlined, width, 50 * scale - 1, 44 * scale)))
            if scale == 2 {
                XCTAssertTrue(isYellow(pixel(outlined, width, 50 * scale - 3, 44 * scale)))
                frame.auras = [EntityAura(shape: selected, selected: false)]
                let hovered = try await fixture.pixels(frame)
                XCTAssertEqual(pixel(hovered, width, 50 * scale - 5, 44 * scale), pixel(before, width, 50 * scale - 5, 44 * scale))
            }
            for y in (43 * scale)..<(53 * scale) {
                for x in (57 * scale)..<(103 * scale) {
                    XCTAssertEqual(pixel(outlined, width, x, y), pixel(before, width, x, y))
                }
            }
            for (x, y) in [(80, 80), (30, 60), (25, 60)] {
                XCTAssertEqual(pixel(outlined, width, x * scale, y * scale), pixel(before, width, x * scale, y * scale))
            }
            frame.auras = []
            let cleared = try await fixture.pixels(frame)
            XCTAssertEqual(cleared, before)
        }

        var frame = try fixture.frame()
        let width = frame.texture.width
        frame.preview = preview
        frame.auras = [EntityAura(shape: selected, selected: true)]
        let clear = try await fixture.pixels(frame)
        let address = ColumnAddress(x: 0, z: 0)
        let wall = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [
                0: SectionPage(
                    y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])],
                    indices: (0..<4096).map { ($0 / 16) % 16 == 4 ? 1 : 0 })
            ],
            sourceBytes: 0, fingerprint: 0)
        _ = await fixture.renderer.retain([address], revision: 1)
        _ = try await fixture.renderer.install(TerrainMesher.build(wall, neighbors: [:], materials: fixture.materials))
        let behind = try await fixture.pixels(frame)
        XCTAssertEqual(pixel(behind, width, 49, 44), pixel(clear, width, 49, 44))
        XCTAssertNotEqual(pixel(behind, width, 80, 80), pixel(clear, width, 80, 80))

        let moved = faces.map { face in
            var result = face
            result.points = Corners(face.points.map { $0 + SIMD3(1.5, 0, 0) })
            return result
        }
        frame.preview = try await fixture.preview(moved + [neighbor])
        frame.auras = []
        let movedBase = try await fixture.pixels(frame)
        frame.auras = [EntityAura(shape: try fixture.shape(moved), selected: true)]
        let movedOutline = try await fixture.pixels(frame)
        XCTAssertTrue(isYellow(pixel(movedOutline, width, 19, 44)))
        XCTAssertEqual(pixel(movedOutline, width, 49, 44), pixel(movedBase, width, 49, 44))
        await fixture.renderer.finish()
    }

    func testCutoutUsesTheCurrentBillboardCameraWithAPreviousPickingPose() async throws {
        let fixture = try Fixture()
        var card = face(-1.5...1.5, -1.25...1.25, texture: 1)
        card.billboard = EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0))
        let source = try fixture.shape([card])
        let posed = source.facing(.init(1, 0, 0))
        XCTAssertTrue(posed.outlineSource === source)
        XCTAssertNotEqual(source.faces, posed.faces)
        let preview = try await fixture.preview([card])
        for forward: SIMD3<Float> in [.init(0, 0, 1), .init(1, 0, 0)] {
            var frame = try fixture.frame(forward: forward)
            let width = frame.texture.width
            let background = try await fixture.pixels(frame)
            frame.preview = preview
            let before = try await fixture.pixels(frame)
            frame.auras = [EntityAura(shape: posed, selected: true)]
            let outlined = try await fixture.pixels(frame)
            XCTAssertEqual(pixel(before, width, 80, 60), pixel(background, width, 80, 60))
            XCTAssertEqual(pixel(outlined, width, 80, 60), pixel(background, width, 80, 60))
            XCTAssertNotEqual(pixel(before, width, 57, 60), pixel(background, width, 57, 60))
            XCTAssertEqual(pixel(outlined, width, 57, 60), pixel(before, width, 57, 60))
            XCTAssertTrue(isYellow(pixel(outlined, width, 49, 60)))
            XCTAssertTrue(isYellow(pixel(outlined, width, 65, 60)))
        }
        await fixture.renderer.finish()
    }

    func testContinuousMoveDrawsTheCachedOutlineAtTheRenderedPosition() async throws {
        let fixture = try Fixture()
        let model = face(-0.5...0.5, -1...1)
        let shape = try fixture.shape([model])
        let translation = SIMD3<Double>(1.5, 0.25, 0)
        let translated = shape.translated(by: translation)
        let aura = EntityAura(shape: translated, selected: true, followsPreview: true)
        XCTAssertTrue(aura.outlineSource === shape)
        XCTAssertEqual(aura.shape.origin, shape.origin + translation)

        var frame = try fixture.frame(scale: 2)
        frame.preview = try await fixture.preview([model])
        frame.previewTranslation = translation
        frame.auras = [aura]
        let moving = try await fixture.pixels(frame)

        var baked = model
        baked.points = Corners(model.points.map { $0 + SIMD3<Float>(translation) })
        frame.preview = try await fixture.preview([baked])
        frame.previewTranslation = .zero
        frame.auras = [EntityAura(shape: try fixture.shape([baked]), selected: true, followsPreview: true)]
        let exact = try await fixture.pixels(frame)
        XCTAssertTrue(moving == exact, "The translated body and outline should match the exact frame")

        frame.previewAcceptedRevision = 1
        frame.isolatedTerrainRevision = 1
        let handedOff = try await fixture.pixels(frame)
        frame.auras = [EntityAura(shape: try fixture.shape([baked]), selected: true)]
        let worldOutline = try await fixture.pixels(frame)
        XCTAssertTrue(handedOff == worldOutline, "The installed scene should keep the published outline")
        await fixture.renderer.finish()
    }

    func testPreviewUsesItsPublishedClippingAndRotation() async throws {
        let fixture = try Fixture()
        let model = face(-1.5...1.5, -1...1)
        let shape = try fixture.shape([model])
        var frame = try fixture.frame()
        let width = frame.texture.width
        frame.isolation = BlockSelection(.init(x: 8, y: 6, z: 8), .init(x: 10, y: 10, z: 9))
        frame.preview = try await fixture.preview([model])
        let body = try await fixture.pixels(frame)
        frame.auras = [EntityAura(shape: shape, selected: true, followsPreview: true)]
        let outlined = try await fixture.pixels(frame)
        XCTAssertTrue(isYellow(pixel(outlined, width, 110, 60)))
        XCTAssertEqual(pixel(outlined, width, 80, 60), pixel(body, width, 80, 60))

        frame.clip = SIMD4(1, 0, 0, 0)
        let cut = try await fixture.pixels(frame)
        XCTAssertTrue(isYellow(pixel(cut, width, 80, 60)))
        XCTAssertFalse(isYellow(pixel(cut, width, 110, 60)))

        frame.clip = .zero
        frame.previewRotation = PreviewRotation(center: fixture.origin.vector, radians: .pi / 3)
        let rotated = try await fixture.pixels(frame)
        XCTAssertTrue(isYellow(pixel(rotated, width, 95, 60)))
        XCTAssertFalse(isYellow(pixel(rotated, width, 110, 60)))
        await fixture.renderer.finish()
    }

    func testShowEntitiesRemovesWorldOutlineAndKeepsTheVisiblePreviewOutline() async throws {
        let fixture = try Fixture()
        let model = face(-1.5...1.5, -1...1)
        let shape = try fixture.shape([model])
        var frame = try fixture.frame()
        let width = frame.texture.width
        frame.view.showsCreatures = false
        let background = try await fixture.pixels(frame)
        frame.auras = [EntityAura(shape: shape, selected: true)]
        let hidden = try await fixture.pixels(frame)
        XCTAssertEqual(hidden, background)

        frame.preview = try await fixture.preview([model])
        frame.auras = [EntityAura(shape: shape, selected: true, followsPreview: true)]
        let outlined = try await fixture.pixels(frame)
        XCTAssertTrue(isYellow(pixel(outlined, width, 49, 60)))

        frame.preview = nil
        let retired = try await fixture.pixels(frame)
        XCTAssertEqual(retired, background)
        await fixture.renderer.finish()
    }

    func testMaskFitsABillboardAndClipsItsBoundsAtTheNearPlane() throws {
        let fixture = try Fixture()
        let device = fixture.renderer.device
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let animation = try XCTUnwrap(device.makeBuffer(length: 16))
        let library = try device.makeDefaultLibrary(bundle: RenderingResources.bundle)
        let outlines = try EntityOutlines(device: device, library: library)
        var frame = try fixture.frame(scale: 2, forward: .init(1, 0, 0))
        var billboard = face(-0.25...0.25, -0.15...0.15)
        billboard.billboard = EntityBillboard(orientation: .init(mode: .center, yaw: 0, pitch: 0))
        frame.auras = [EntityAura(shape: try fixture.shape([billboard]), selected: true)]
        let parallel = maskCamera(frame.camera)
        let mask = try XCTUnwrap(
            outlines.encodeMask(
                frame, command: command, materials: fixture.renderer.materialResources, sceneCamera: parallel, previewCamera: nil, previewYaw: 0,
                animation: animation, slot: 0))
        XCTAssertTrue((20...36).contains(mask.area.z))
        XCTAssertTrue((12...28).contains(mask.area.w))

        let perspective = CameraSnapshot(
            position: fixture.origin.vector, forward: .init(0, 0, 1), aspect: 4.0 / 3, inputAt: nil)
        frame = DrawableFrame(texture: frame.texture, camera: perspective)
        frame.pixelScale = 2
        var crossing = face(0.005...0.085, -0.025...0.025, z: 0.02)
        crossing.points = Corners(crossing.points.map { SIMD3($0.x, $0.y, $0.x > 0.05 ? 0.25 : $0.z) })
        frame.auras = [EntityAura(shape: try fixture.shape([crossing]), selected: true)]
        let clipped = try XCTUnwrap(
            outlines.encodeMask(
                frame, command: command, materials: fixture.renderer.materialResources, sceneCamera: maskCamera(perspective), previewCamera: nil, previewYaw: 0,
                animation: animation, slot: 0))
        XCTAssertLessThan(clipped.area.z, frame.texture.width * 3 / 4)
        XCTAssertLessThan(clipped.area.w, frame.texture.height / 2)
        frame.auras = [EntityAura(shape: try fixture.shape([face(-0.03...0.03, -0.03...0.03, z: 0.02)]), selected: true)]
        XCTAssertNil(
            try outlines.encodeMask(
                frame, command: command, materials: fixture.renderer.materialResources, sceneCamera: maskCamera(perspective), previewCamera: nil, previewYaw: 0,
                animation: animation, slot: 0))
    }

    private func maskCamera(_ camera: CameraSnapshot) -> CameraFrame {
        let scale = camera.orthographicSpan.map { 2 / $0 } ?? 1 / CameraSnapshot.tangent
        return CameraFrame(
            right: SIMD4(camera.right, 0), up: SIMD4(camera.up, 0), forward: SIMD4(camera.forward, 0),
            projection: SIMD4(scale / camera.aspect, scale, camera.orthographicSpan == nil ? 0.1 : 1 / 4096, 0),
            clip: .zero, clip2: .zero, fog: .zero, flags: camera.orthographicSpan == nil ? 0 : RenderOrthographicProjection, daylightLevel: 0)
    }

    private func face(_ x: ClosedRange<Float>, _ y: ClosedRange<Float>, z: Float = 0, texture: Int = 0) -> SurfaceFace {
        SurfaceFace(
            points: [
                .init(x.lowerBound, y.lowerBound, z), .init(x.upperBound, y.lowerBound, z), .init(x.upperBound, y.upperBound, z),
                .init(x.lowerBound, y.upperBound, z),
            ],
            uv: [.init(0, 1), .init(1, 1), .init(1, 0), .zero], texture: texture, color: SIMD4(repeating: 1),
            material: .init(alpha: texture == 0 ? .opaque : .cutout))
    }

    private func pixel(_ pixels: [UInt8], _ width: Int, _ x: Int, _ y: Int) -> ArraySlice<UInt8> {
        let start = (y * width + x) * 4
        return pixels[start..<(start + 4)]
    }

    private func isYellow(_ pixel: ArraySlice<UInt8>) -> Bool {
        pixel[pixel.startIndex] < 150 && pixel[pixel.startIndex + 1] > 180 && pixel[pixel.startIndex + 2] > 225
    }
}
