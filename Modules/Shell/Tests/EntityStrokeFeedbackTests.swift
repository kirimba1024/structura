import Assets
import Document
import Editing
import Formats
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@MainActor final class EntityStrokeFeedbackTests: XCTestCase {
    func testMarkersKeepSeparateFractionalPositionsAndSizesAtTheWorldBorder() throws {
        let origin = BlockPosition(x: 29_999_980, y: -32, z: -29_999_980)
        var preview = EntityStrokePreview(origin: origin)
        let entities = try WorldEntity.read(.list(type: 10, nodes()))
        for entity in entities { preview.append(entity, translatedBy: origin.vector) }
        XCTAssertEqual(preview.count, 4)
        XCTAssertEqual(preview.byteCount, 128)
        for (index, entity) in entities.enumerated() {
            let box = try XCTUnwrap(EntityBounds.box(entity))
            for axis in 0..<3 {
                XCTAssertEqual(Double(preview.bounds[index * 2][axis]), box.lower[axis], accuracy: 0.00001)
                XCTAssertEqual(Double(preview.bounds[index * 2 + 1][axis]), box.upper[axis], accuracy: 0.00001)
            }
        }
        XCTAssertNotEqual(preview.bounds[0], preview.bounds[2])
        for _ in 0..<EntityStrokePreview.limit { preview.append(entities[0], translatedBy: origin.vector) }
        XCTAssertEqual(preview.count, EntityStrokePreview.limit)
        XCTAssertEqual(preview.totalCount, EntityStrokePreview.limit + 4)
        XCTAssertLessThanOrEqual(preview.byteCount, 256 << 10)
    }

    func testActiveEntityStrokeShowsEachObjectWithoutBlockBoundsOrDetailedMeshing() async throws {
        let fixture = try structurePathFixture()
        let editing = fixture.editing
        try editing.placeCopy(clipboard(), blocks: false, creatures: true, stamping: true)
        let ray = BlockRay(origin: SIMD3(8.125, 20, 8.125), direction: SIMD3(0, -1, 0))
        XCTAssertTrue(editing.beginStructureStroke(ray))
        await editing.placement.waitForStamping()
        let markers = try XCTUnwrap(editing.entityStrokePreview)
        XCTAssertEqual(markers.count, 4)
        XCTAssertTrue(editing.structureStrokeBounds.isEmpty)
        XCTAssertEqual(fixture.previews.count, 0)
        XCTAssertNil(editing.presentedPreview?.edit)
        XCTAssertFalse(editing.canApplyPreview)
        guard case .stamps(let plan) = editing.preview else { return XCTFail("Missing stroke") }
        let edit = try XCTUnwrap(plan.edits.first)
        let placed = try WorldEntity.read(.list(type: 10, try XCTUnwrap(edit.clipboard?.entities)))
        XCTAssertEqual(placed.count, markers.count)
        for (index, entity) in placed.enumerated() {
            let box = try XCTUnwrap(EntityBounds.box(entity))
            let lower = box.lower + edit.selection.lower.vector - markers.origin.vector
            for axis in 0..<3 { XCTAssertEqual(Double(markers.bounds[index * 2][axis]), lower[axis], accuracy: 0.00001) }
        }
        editing.cancelStroke()
        XCTAssertNil(editing.entityStrokePreview)
        XCTAssertNil(editing.placement.strokePreview)
        await editing.finish()
    }

    func testImmediateEscapeDiscardsHeldEntityRaysAndLateReleaseButKeepsTheTemplate() async throws {
        let began = expectation(description: "Entity surface read held")
        let gate = BrushPathReadGate(began)
        defer { Task { await gate.release() } }
        let fixture = try structurePathFixture(gate: gate)
        let editing = fixture.editing
        try editing.placeCopy(clipboard(), blocks: false, creatures: true, stamping: true)
        editing.setApplyImmediately(true)
        XCTAssertTrue(editing.beginStructureStroke(fixture.ray(8, 8)))
        await fulfillment(of: [began], timeout: 3)
        editing.sampleStructureStroke(fixture.ray(12, 8))
        editing.cancel()
        editing.releaseStructureStroke(fixture.ray(16, 8))
        await gate.release()
        await editing.placement.waitForStamping()
        await editing.previewWork.wait()
        await editing.waitForAction()
        XCTAssertFalse(editing.placement.drawingStructureStroke)
        XCTAssertTrue(editing.isStamping)
        XCTAssertNil(editing.preview)
        XCTAssertNil(editing.entityStrokePreview)
        XCTAssertEqual(editing.placement.structureSampleStorageBytes, 0)
        let cancelled = await editing.document.history()
        XCTAssertTrue(cancelled.entries.isEmpty)
        let next = BlockRay(origin: SIMD3(20.125, 20, 8.125), direction: SIMD3(0, -1, 0))
        XCTAssertTrue(editing.beginStructureStroke(next))
        editing.releaseStructureStroke(next)
        await editing.placement.waitForStamping()
        await editing.waitForAction()
        let history = await editing.document.history()
        XCTAssertEqual(history.entries.count, 1, editing.statusModel.message)
        let placed = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertEqual(placed?.entities.count, 4)
        editing.undo()
        await editing.waitForAction()
        let undone = try await editing.document.column(.init(x: 1, z: 0))
        XCTAssertTrue(undone?.entities.isEmpty == true)
        await editing.finish()
    }

    func testOffscreenMarkersAreInstancedReusedAndReleasedAfterCancellation() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let origin = BlockPosition(x: 29_999_980, y: 0, z: -29_999_980)
        let camera = CameraSnapshot(
            position: origin.vector + SIMD3(1, 2, 4), forward: simd_normalize(SIMD3<Float>(0, -1.5, -4)), aspect: 1, inputAt: nil,
            orthographicSpan: 3)
        var frame = DrawableFrame(texture: target, camera: camera)
        frame.view.clouds = false
        frame.view.weatherMode = .clear
        frame.time = 0
        let empty = await pixels(renderer, frame: frame)
        var markers = EntityStrokePreview(origin: origin)
        let entities = try WorldEntity.read(.list(type: 10, Array(nodes().prefix(2))))
        markers.append(entities[0], translatedBy: origin.vector)
        frame.entityStroke = markers
        let first = await pixels(renderer, frame: frame)
        XCTAssertNotEqual(first, empty)
        markers.append(entities[1], translatedBy: origin.vector)
        frame.entityStroke = markers
        let both = await pixels(renderer, frame: frame)
        XCTAssertNotEqual(both, first)
        _ = await pixels(renderer, frame: frame)
        let uploads = await renderer.entityStrokeUploads
        let bytes = await renderer.entityStrokeBytes
        XCTAssertEqual(uploads, 2)
        XCTAssertEqual(bytes, 64)
        frame.entityStroke = nil
        let cleared = await pixels(renderer, frame: frame)
        XCTAssertEqual(cleared, empty)
        let released = await renderer.entityStrokeBytes
        XCTAssertEqual(released, 0)
        await renderer.finish()
    }

    private func pixels(_ renderer: MetalRenderer, frame: DrawableFrame) async -> [UInt8] {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                await renderer.draw(frame) { _, error in
                    XCTAssertNil(error)
                    done.resume()
                }
            }
        }
        let target = frame.texture
        var bytes = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&bytes, bytesPerRow: target.width * 4, from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return bytes
    }

    private func clipboard() -> BlockClipboard {
        BlockClipboard(
            dataVersion: 3955, size: SIMD3(repeating: 1), palette: [.air], indices: [BlockClipboard.omitted], objects: [], entities: nodes(),
            entityScope: .entity)
    }

    private func nodes() -> [NBT] {
        [
            ("minecraft:item", SIMD3<Double>(0.125, 0, 0.125)), ("minecraft:item", SIMD3(0.75, 0, 0.125)),
            ("minecraft:cow", SIMD3(0.25, 0, 0.75)), ("minecraft:area_effect_cloud", SIMD3(0.75, 0, 0.75)),
        ].map { identifier, position in
            var fields: [String: NBT] = [
                "id": .string(identifier), "Pos": .list(type: 6, [.double(position.x), .double(position.y), .double(position.z)]),
                "Radius": .float(0.4), "Foreign": .long(9_007_199_254_740_993),
            ]
            if identifier == "minecraft:item" { fields["Item"] = .compound(["id": .string("minecraft:diamond"), "count": .int(1)]) }
            return .compound(fields)
        }
    }
}
