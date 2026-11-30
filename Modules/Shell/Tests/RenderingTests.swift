import Analysis
import Assets
import Formats
import Meshing
import Metal
import QuartzCore
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell
@testable import WorldModel

final class RenderingTests: XCTestCase {
    func testRejectedVolumeReturnsEveryFrameSlotAndSignalsEncodingOnce() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 32, height: 32, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let plain = DrawableFrame(texture: texture, camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
        for _ in 0..<4 {
            let encoded = DispatchSemaphore(value: 0)
            let completed = DispatchSemaphore(value: 0)
            var rejected = plain
            rejected.volumeOverlay = VolumeOverlay(origin: .zero, parts: [.init(points: [.zero], color: .zero)])
            rejected.encoded = { _ = encoded.signal() }
            let submission = rejected
            await Task {
                await renderer.draw(submission) { _, error in
                    XCTAssertEqual(error, "Invalid 3D volume geometry")
                    completed.signal()
                }
            }.value
            XCTAssertEqual(encoded.wait(timeout: .now()), .success)
            XCTAssertEqual(encoded.wait(timeout: .now()), .timedOut)
            XCTAssertEqual(completed.wait(timeout: .now()), .success)
            XCTAssertEqual(completed.wait(timeout: .now()), .timedOut)
        }
        _ = try await image(renderer, frame: plain)
        await renderer.finish()
        let data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
    }

    func testVolumeContinuationKeepsViewportClippingForFogAndGuides() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let width = 80
        let height = 48
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let eye = SIMD3<Double>(12, 10, -12)
        let camera = CameraSnapshot(
            position: eye, forward: simd_normalize(SIMD3<Float>(SIMD3<Double>(4, 4, 4) - eye)), aspect: Float(width) / Float(height), inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.time = 0
        let clear = try await image(renderer, frame: frame)
        let bounds = BlockSelection(.zero, .init(x: 7, y: 7, z: 7))
        let volume = try VolumeOverlay.surface(.init(repeating: true, count: 512), size: SIMD3(repeating: 8))
        frame.volumeOverlay = VolumeOverlay(
            origin: .zero, parts: [.init(points: volume, color: SIMD4(0.8, 0.2, 0.9, 0.3), kind: UInt32(ProjectionLayers.envelope.rawValue))])
        frame.selection = SelectionOverlay(selection: bounds, preview: false, erase: false)
        frame.guides = GuideLines(chunks: true, sections: true, height: 0...15, buildPlane: bounds, planeY: 0)
        let whole = try await image(renderer, frame: frame)
        frame.visibleArea = SIMD4(width / 2, 0, width / 2, height)
        let clipped = try await image(renderer, frame: frame)
        var changed = 0
        for y in 0..<height {
            for x in 0..<width {
                let first = (x + y * width) * 4
                let range = first..<(first + 4)
                XCTAssertEqual(clipped[range], x < width / 2 ? clear[range] : whole[range], "Pixel \(x), \(y)")
                if x >= width / 2, clipped[range] != clear[range] { changed += 1 }
            }
        }
        XCTAssertGreaterThan(changed, 20)
        await renderer.finish()
    }

    func testIsolateFloorGridIsOccludedByOpaqueBlocks() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(
            position: SIMD3(8, 12, -3), forward: simd_normalize(SIMD3(0, -1, 1)), aspect: 128.0 / 96, inputAt: nil, orthographicSpan: 12)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.isolation = BlockSelection(.zero, .init(x: 15, y: 15, z: 15))
        frame.view.animatedTextures = false
        frame.time = 0
        let floor = GuideLines(chunks: false, sections: false, height: 0...15, buildPlane: .init(.init(x: 1, y: 0, z: 1), .init(x: 15, y: 0, z: 15)), planeY: 0)
        let empty = try await image(renderer, frame: frame)
        frame.guides = floor
        let openGrid = try await image(renderer, frame: frame)

        let cells = (0..<4096).map { index -> UInt16 in
            (5...10).contains(index % 16) && (5...10).contains((index / 16) % 16) && index / 256 < 4 ? 1 : 0
        }
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, try BlockCatalog.resolve("stone")], indices: cells)], sourceBytes: 0, fingerprint: 0)
        frame.isolatedTerrain = try await renderer.prepareIsolation([TerrainMesher.build(column, neighbors: [:], materials: materials)])
        frame.guides = nil
        let blocks = try await image(renderer, frame: frame)
        frame.guides = floor
        let combined = try await image(renderer, frame: frame)

        var occluded = 0
        var visible = 0
        var leaks = 0
        for first in stride(from: 0, to: combined.count, by: 4) {
            let pixel = first..<(first + 4)
            if blocks[pixel] != empty[pixel] {
                if openGrid[pixel] != empty[pixel] { occluded += 1 }
                if combined[pixel] != blocks[pixel] { leaks += 1 }
            } else if combined[pixel] != empty[pixel] {
                visible += 1
            }
        }
        XCTAssertGreaterThan(occluded, 20)
        XCTAssertGreaterThan(visible, 20)
        XCTAssertEqual(leaks, 0)
        await renderer.finish()
    }

    func testSelectionOutlineKeepsTheSamePixelsAcrossAndBehindAWorldFace() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let pixel: [UInt8] = [96, 96, 96, 255]
        let gray = Array(repeating: pixel, count: 256).flatMap { $0 }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: gray)], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(8, 8, -12), forward: SIMD3(0, 0, 1), aspect: 128.0 / 96, inputAt: nil, orthographicSpan: 16)
        var frame = DrawableFrame(texture: texture, camera: camera)
        frame.view.animatedTextures = false
        frame.time = 0

        func selection(at z: Int) -> SelectionOverlay {
            SelectionOverlay(selection: BlockSelection(.init(x: 6, y: 6, z: z), .init(x: 9, y: 9, z: z)), preview: false, erase: false)
        }
        func yellowPixels(_ bytes: [UInt8]) -> [Int] {
            stride(from: 0, to: bytes.count, by: 4).filter { bytes[$0] < 140 && bytes[$0 + 1] > 190 && bytes[$0 + 2] > 230 }
        }

        frame.selection = selection(at: 8)
        let clearScene = try await image(renderer, frame: frame)
        let expected = yellowPixels(clearScene)
        XCTAssertGreaterThan(expected.count, 100)

        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [
                0: SectionPage(y: 0, palette: [BlockState.air, try BlockCatalog.resolve("stone")], indices: (0..<4096).map { ($0 / 16) % 16 == 4 ? 1 : 0 })
            ],
            sourceBytes: 0, fingerprint: 0)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install(TerrainMesher.build(column, neighbors: [:], materials: materials))
        frame.selection = nil
        let wall = try await image(renderer, frame: frame)
        XCTAssertNotEqual(wall, clearScene)
        XCTAssertTrue(yellowPixels(wall).isEmpty)
        for z in [3, 4, 8] {
            frame.selection = selection(at: z)
            let pixels = try await image(renderer, frame: frame)
            XCTAssertEqual(yellowPixels(pixels), expected, "Selection plane Z = \(z)")
            for index in expected { XCTAssertEqual(pixels[index..<(index + 4)], clearScene[index..<(index + 4)]) }
        }
        await renderer.finish()
    }

    func testSubmittedCaptureMatchesTheGPUTextureWithUnalignedRows() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(
            textures: [TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(80), 150, 210, 255], count: 256).flatMap { $0 })], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let column = ChunkColumn(
            address: .init(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [try BlockCatalog.resolve("stone")], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0,
            fingerprint: 0)
        _ = await renderer.retain([column.address], revision: 1)
        _ = try await renderer.install(TerrainMesher.build(column, neighbors: [:], materials: materials))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 37, height: 21, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let frame = DrawableFrame(
            texture: texture, camera: CameraSnapshot(position: SIMD3(8, 8, -24), forward: SIMD3(0, 0, 1), aspect: 37.0 / 21, inputAt: nil))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("structura-frame-" + UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        await renderer.capture(to: file)
        var expected = try await image(renderer, frame: frame)
        await renderer.finish()
        for i in stride(from: 0, to: expected.count, by: 4) {
            expected.swapAt(i, i + 2)
            expected[i + 3] = 255
        }
        XCTAssertEqual(try Data(contentsOf: file), try ExportImages.png(expected, width: 37, height: 21))
    }

    func testFrameHitchPreservesDisplayRequestAndActualGPUCompletionTimeline() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: CACurrentMediaTime())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 32, height: 32, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let time = CACurrentMediaTime()
        var frame = DrawableFrame(texture: target, camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
        frame.callbackAt = time - 0.01
        frame.requestedAt = time
        frame.requestInterval = 80
        frame.displayDeadline = time - 0.005
        frame.targetPresentationAt = time + 0.01
        let expected = try await image(renderer, frame: frame)
        let data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let hitches = try XCTUnwrap(report["recent_hitches"] as? [[String: Any]])
        let sample = try XCTUnwrap(hitches.last?["frame"] as? [String: Any])
        let timing = try XCTUnwrap(sample["timing"] as? [String: Double])
        XCTAssertNotNil(sample["id"])
        XCTAssertEqual(timing["callbackAt"], frame.callbackAt)
        XCTAssertEqual(timing["requestedAt"], time)
        XCTAssertEqual(timing["submissionDeadline"], frame.displayDeadline)
        XCTAssertEqual(timing["targetPresentationAt"], frame.targetPresentationAt)
        let encoding = try XCTUnwrap(timing["encodingStartedAt"])
        let commitStart = try XCTUnwrap(timing["commitStartedAt"])
        let commitEnd = try XCTUnwrap(timing["commitFinishedAt"])
        let gpuStart = try XCTUnwrap(timing["gpuStartedAt"])
        let gpuEnd = try XCTUnwrap(timing["gpuFinishedAt"])
        let callback = try XCTUnwrap(timing["completionCallbackAt"])
        let recorded = try XCTUnwrap(timing["completionRecordedAt"])
        XCTAssertGreaterThanOrEqual(encoding, time)
        XCTAssertGreaterThanOrEqual(commitStart, encoding)
        XCTAssertGreaterThanOrEqual(commitEnd, commitStart)
        XCTAssertGreaterThanOrEqual(gpuEnd, gpuStart)
        XCTAssertGreaterThanOrEqual(callback, gpuEnd)
        XCTAssertGreaterThanOrEqual(recorded, callback)
        XCTAssertEqual(try XCTUnwrap(sample["gpu"] as? Double), (gpuEnd - gpuStart) * 1000, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(sample["deadlineLateness"] as? Double), (commitEnd - (time - 0.005)) * 1000, accuracy: 0.001)
        XCTAssertNil(timing["presentedAt"], "Offscreen completion must not invent a presentation")
        await renderer.finish()
        let off = try MetalRenderer(device: device, materials: materials, openedAt: time, diagnostics: .off)
        let actual = try await image(off, frame: frame)
        XCTAssertEqual(actual, expected)
        let offData = await off.report()
        let offReport = try XCTUnwrap(JSONSerialization.jsonObject(with: offData) as? [String: Any])
        XCTAssertTrue((offReport["recent_hitches"] as? [Any])?.isEmpty == true)
        XCTAssertTrue((offReport["recent_frames"] as? [Any])?.isEmpty == true)
        await off.finish()
    }

    func testFinishRejectsAnUnsubmittedCaptureAndLateTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: CACurrentMediaTime())
        let address = ColumnAddress(x: 0, z: 0)
        _ = await renderer.retain([address], revision: 1)
        await renderer.capture(to: FileManager.default.temporaryDirectory.appendingPathComponent("unsubmitted.png"))
        await renderer.finish()
        let packet = TerrainPacket(address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        let accepted = try await renderer.install(packet)
        XCTAssertNil(accepted)
        let data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(report["gpu_in_flight"] as? Int, 0)
        XCTAssertEqual(report["capture_pending"] as? Bool, false)
        XCTAssertEqual(report["capture_or_gpu_error"] as? String, "Requested frame capture was not submitted")
        let target = try XCTUnwrap(device.makeTexture(descriptor: .texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 1, height: 1, mipmapped: false)))
        let encoded = DispatchSemaphore(value: 0)
        var rejected = DrawableFrame(texture: target, camera: CameraSnapshot(position: .zero, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil))
        rejected.encoded = { _ = encoded.signal() }
        await renderer.draw(rejected)
        XCTAssertEqual(encoded.wait(timeout: .now()), .success, "Rejected frames must release the viewport submission slot too")
        XCTAssertEqual(encoded.wait(timeout: .now()), .timedOut)
    }
}

extension RenderingTests {
    func testGridAndCreatureVisibilityPreserveTerrainWaterObjectsAndPreviewPixels() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: [:])
        let objects = ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data(), version: "fixture", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:], properties: [:])
        let materials = MaterialLibrary(
            textures: [
                TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024)),
                TexturePixels(name: "water_still", rgba: (0..<256).flatMap { _ in [UInt8(40), 90, 220, 180] }),
            ],
            layers: ["stone": 0, "water_still": 1, "water_flow": 1], objects: objects)
        let size = SIMD3(32, 2, 16)
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let value = BlockClipboard(
            dataVersion: 3955, size: size, palette: [stone, water],
            indices: (0..<(size.x * size.y * size.z)).map { $0 / (size.x * size.z) == 0 || $0 % size.x % 7 == 0 ? 0 : 1 }, objects: [])
        let columns = try ClipboardColumns.build(value, at: .init(x: -8, y: 0, z: 0))
        let quad = ObjectQuad(
            points: [SIMD3(2, 2, 4), SIMD3(4, 2, 4), SIMD3(4, 5, 4), SIMD3(2, 5, 4)],
            uv: [.zero, SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], tint: 0xff00_00ff)
        var packets = columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }
        let index = try XCTUnwrap(packets.firstIndex { $0.address == .init(x: 0, z: 0) })
        packets[index].objects = [quad, quad.translated(SIMD3(4, 0, 0)).creature()]
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(packets, documentRevision: 0)
        try await renderer.setSceneObjects(SceneObjects(origin: .zero, quads: [quad.translated(SIMD3(8, 0, 0)).creature()]))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(8, 12, -20), forward: simd_normalize(SIMD3<Float>(0, -8, 25)), aspect: 1.5, inputAt: nil)
        let point = BlockPosition(x: -2, y: 1, z: 2)
        let preview = try await renderer.preparePreview(PreviewGeometry(vertices: [], origin: point, changedCells: 1, replacedBlocks: [point]))
        var cases: [String: [UInt8]] = [:]
        for grid in [false, true] {
            for creatures in [false, true] {
                for mode in 0..<3 {
                    var frame = DrawableFrame(texture: texture, camera: camera, preview: mode == 1 ? preview : nil)
                    frame.view.surfaceGrid = grid
                    frame.view.showsCreatures = creatures
                    frame.view.animatedTextures = false
                    if mode == 2 { frame.clip = SIMD4(1, 0, 0, 0) }
                    frame.referenceTerrain = true
                    let expected = try await image(renderer, frame: frame)
                    frame.referenceTerrain = false
                    let actual = try await image(renderer, frame: frame)
                    XCTAssertEqual(actual, expected, "Grid \(grid), creatures \(creatures), mode \(mode)")
                    cases["\(grid)-\(creatures)-\(mode)"] = actual
                }
            }
        }
        XCTAssertNotEqual(cases["false-true-0"], cases["false-false-0"])
        XCTAssertNotEqual(cases["false-true-0"], cases["true-true-0"])
        XCTAssertNotEqual(cases["true-true-0"], cases["true-true-1"])
        await renderer.finish()
    }

    func testEraseGhostDoesNotRevealTheSkyOrBlocksBehindIt() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let before = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [stone], indices: [0], objects: [])
        let empty = BlockClipboard(dataVersion: 3955, size: SIMD3(1, 1, 1), palette: [.air], indices: [0], objects: [])
        let geometry = try PreviewGeometry.build(before: before, after: empty, origin: .zero, materials: materials)
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let prepared = try await renderer.preparePreview(geometry)
        let preview = try XCTUnwrap(prepared)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 64, height: 64, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(0.5, 0.5, -3), forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        let frame = DrawableFrame(texture: texture, camera: camera, preview: preview)
        let sky = try await image(renderer, frame: frame)
        let background = try ClipboardColumns.build(before, at: BlockPosition(x: 0, y: 0, z: 2))
        _ = await renderer.retain(Set(background.keys), revision: 1)
        _ = try await renderer.install(background.values.map { TerrainMesher.build($0, neighbors: background, materials: materials) }, documentRevision: 0)
        let backed = try await image(renderer, frame: frame)
        for y in 29...35 {
            for x in 29...35 {
                let offset = (y * 64 + x) * 4
                XCTAssertEqual(Array(sky[offset..<offset + 4]), Array(backed[offset..<offset + 4]))
                XCTAssertGreaterThan(sky[offset + 2], sky[offset + 1])
            }
        }
        await renderer.finish()
    }

    func testSparsePreviewKeepsOtherColumnsIdenticalToTheReferencePath() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let value = BlockClipboard(
            dataVersion: 3955, size: SIMD3(5, 1, 1), palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: [1, 0, 1, 0, 1],
            objects: [])
        let columns = try ClipboardColumns.build(value, at: BlockPosition(x: -2, y: 0, z: 0))
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        _ = await renderer.retain(Set(columns.keys), revision: 1)
        _ = try await renderer.install(columns.values.map { TerrainMesher.build($0, neighbors: columns, materials: materials) }, documentRevision: 0)
        let point = BlockPosition(x: -2, y: 0, z: 0)
        let mask = PreviewGeometry(vertices: [], origin: point, changedCells: 1, replacedBlocks: [point])
        let preview = try await renderer.preparePreview(mask)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 96, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(0.5, 1, -6), forward: simd_normalize(SIMD3<Float>(0, -0.5, 6)), aspect: 2, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        let original = try await image(renderer, frame: frame)
        frame.preview = preview
        for mode in 0..<4 {
            frame.view.surfaceGrid = mode == 1
            frame.view.showsCreatures = mode != 2
            frame.clip = mode == 3 ? SIMD4(0, 1, 0, 0.9) : .zero
            frame.referenceTerrain = true
            let reference = try await image(renderer, frame: frame)
            frame.referenceTerrain = false
            let optimized = try await image(renderer, frame: frame)
            XCTAssertEqual(optimized, reference)
            if mode == 0 { XCTAssertNotEqual(optimized, original) }
        }
        await renderer.finish()
    }

    func testIndexedTerrainCrossesTheSixteenBitChunkBoundaryWithoutChangingPixels() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let address = ColumnAddress(x: 0, z: 0)
        func quads(_ x: Int) -> [TerrainQuad] {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[x + 2 * 16 + 2 * 256] = 1
            let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
            let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
            return TerrainMesher.build(column, neighbors: [:], materials: materials).opaque
        }
        let first = quads(2)
        let last = quads(10)
        XCTAssertFalse(first.isEmpty)
        XCTAssertFalse(last.isEmpty)
        func packet(_ faces: [TerrainQuad]) -> TerrainPacket {
            TerrainPacket(address: address, opaque: faces, translucent: [], minimumY: 0, maximumY: 16, sourceFingerprint: 0, approximateStates: [])
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 192, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(7, 9, -16), forward: simd_normalize(SIMD3<Float>(0, -6, 19)), aspect: 1.5, inputAt: nil)
        var frame = DrawableFrame(texture: texture, camera: camera)
        _ = await renderer.retain([address], revision: 1)
        _ = try await renderer.install(packet(first + last))
        frame.referenceTerrain = true
        let expected = try await image(renderer, frame: frame)
        frame.referenceTerrain = false
        let compact = try await image(renderer, frame: frame)
        XCTAssertEqual(compact, expected)
        let repeats = (16_384 + first.count - 1) / first.count
        let large = (0..<repeats).flatMap { _ in first } + last
        _ = try await renderer.install(packet(large))
        let actual = try await image(renderer, frame: frame)
        XCTAssertEqual(actual, expected)
        _ = try await renderer.install(packet(first))
        let missingLast = try await image(renderer, frame: frame)
        XCTAssertNotEqual(missingLast, expected)
        await renderer.finish()
    }

    func testAtomicReplacementRejectsStaleNeighborWithoutDiscardingCoverage() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: CACurrentMediaTime())
        let a = ColumnAddress(x: 0, z: 0)
        let b = a.offset(1, 0)
        func packet(_ address: ColumnAddress, height: Int) -> TerrainPacket {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[2 + 2 * 16 + height * 256] = 1
            let page = SectionPage(y: 0, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
            let column = ChunkColumn(address: address, dataVersion: 3955, sections: [0: page], sourceBytes: 0, fingerprint: 0)
            return TerrainMesher.build(column, neighbors: [:], materials: materials)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let camera = CameraSnapshot(position: SIMD3(10, 15, -24), forward: simd_normalize(SIMD3<Float>(0, -12, 26)), aspect: 1, inputAt: nil)
        let frame = DrawableFrame(texture: texture, camera: camera)
        _ = await renderer.retain([a, b], revision: 1)
        let old = [packet(a, height: 2), packet(b, height: 2)]
        let updated = [packet(a, height: 6), packet(b, height: 6)]
        XCTAssertTrue(old.allSatisfy { !$0.opaque.isEmpty })
        XCTAssertTrue(updated.allSatisfy { !$0.opaque.isEmpty })
        let initial = try await renderer.install(old, documentRevision: 0)
        XCTAssertEqual(initial, 1)
        let before = try await image(renderer, frame: frame)
        await renderer.invalidate([a, b], documentRevision: 2)
        let stale = try await renderer.install(old, documentRevision: 1)
        XCTAssertNil(stale)
        let retainedImage = try await image(renderer, frame: frame)
        XCTAssertEqual(retainedImage, before)
        let reportData = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: reportData) as? [String: Any])
        XCTAssertEqual(report["resident_columns"] as? Int, 2)
        let accepted = try await renderer.install(updated, documentRevision: 2)
        XCTAssertEqual(accepted, 1)
        let current = try await image(renderer, frame: frame)
        XCTAssertNotEqual(current, before)
        let late = try await renderer.install(old, documentRevision: 0)
        XCTAssertNil(late)
        let afterLate = try await image(renderer, frame: frame)
        XCTAssertEqual(afterLate, current)
        let resident = await renderer.retain([a, b], revision: 2)
        XCTAssertEqual(resident, [a, b])
        await renderer.finish()
    }

    private func image(_ renderer: MetalRenderer, frame: DrawableFrame) async throws -> [UInt8] {
        let error = await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            Task { await renderer.draw(frame) { _, error in done.resume(returning: error) } }
        }
        if let error { throw WorldError.invalid(error) }
        let texture = frame.texture
        var bytes = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&bytes, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        return bytes
    }
}
