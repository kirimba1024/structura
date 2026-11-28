import Editing
import MapsCore
import Meshing
import Metal
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class BrushFootprintTests: XCTestCase {
    @MainActor func testStrokeVolumeHasVisibleVerticalEdgesAndKeepsItsCapturedRemovalColor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 128, height: 128)
        let camera = CameraSnapshot(
            position: SIMD3(4.5, 2.5, 10), forward: SIMD3(0, 0, -1), aspect: 1, inputAt: nil, orthographicSpan: 3)
        let outside = try XCTUnwrap(camera.project(SIMD3(4, 2.5, 5)))
        let seam = try XCTUnwrap(camera.project(SIMD3(5, 2.5, 5)))
        let cells: Set<BlockPosition> = [.init(x: 4, y: 2, z: 4), .init(x: 5, y: 2, z: 4)]
        for scale in [1, 2] {
            var frame = viewport.sceneFrame(texture: try SceneCapture.texture(in: session, width: 128 * scale, height: 128 * scale), camera: camera)
            frame.selection = nil
            frame.hover = nil
            frame.brush = nil
            frame.guides = nil
            frame.auras = []
            frame.view.clouds = false
            frame.view.distanceFog = false
            frame.view.fluidFog = false
            frame.view.animatedTextures = false
            frame.time = 0
            let base = try await SceneCapture.pixels(frame, in: session)
            for erase in [false, true] {
                for shape in [BrushStrokeOutline.Shape.surface, .volume] {
                    frame.strokeOutline = try XCTUnwrap(BrushStrokeOutline.build(cells, shape: shape, erase: erase))
                    let pixels = try await SceneCapture.pixels(frame, in: session)
                    func coloredPixels(at horizontal: Float) -> Int {
                        let x = Int((horizontal + 1) * Float(frame.texture.width) / 2)
                        let y = frame.texture.height / 2
                        var colored = 0
                        for dy in -3 * scale...3 * scale {
                            for dx in -4 * scale...4 * scale {
                                let i = ((y + dy) * frame.texture.width + x + dx) * 4
                                guard pixels[i...i + 3] != base[i...i + 3] else { continue }
                                let b = Int(pixels[i])
                                let g = Int(pixels[i + 1])
                                let r = Int(pixels[i + 2])
                                if erase ? r > b + 40 && r > g + 40 : b > r + 40 && g > r + 40 { colored += 1 }
                            }
                        }
                        return colored
                    }
                    let colored = coloredPixels(at: outside.x)
                    if shape == .volume { XCTAssertGreaterThan(colored, 3 * scale) } else { XCTAssertEqual(colored, 0) }
                    XCTAssertEqual(coloredPixels(at: seam.x), 0, "The shared face must have no visible seam")
                }
            }
        }
        await session.shutdown()
    }

    @MainActor func testTerrainHoverReachesTheFrameAsAGroundFootprintAndNeverAPaintEdit() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.brushModel.brushShape = .disk
        editing.brushModel.brushRadius = 2
        editing.brushModel.placeBlocks = true
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0, y: 0, width: 800, height: 600)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try XCTUnwrap(
            device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 800, height: 600, mipmapped: false)))
        let camera = CameraSnapshot(position: SIMD3(12, 12, 12), forward: SIMD3(-0.5, -0.7, -0.5), aspect: 4 / 3, inputAt: nil)
        session.hover(fixture.ray(8.5))
        await session.inspection.waitUntilIdle()
        XCTAssertEqual(editing.brushHoverPoint, .init(x: 8, y: 1, z: 2))
        session.choosePointerTool(.terrain)
        for operation in [TerrainOperation.raise, .lower, .level, .smooth] {
            editing.brushModel.terrainOperation = operation
            for shape in [BrushShape.disk, .square] {
                editing.brushModel.terrainShape = shape
                var ray = fixture.ray(8.5)
                ray.terrain = true
                session.hover(ray)
                await session.inspection.waitUntilIdle()
                let brush = try XCTUnwrap(viewport.sceneFrame(texture: texture, camera: camera).brush)
                XCTAssertEqual(brush.center, .init(x: 8, y: 0, z: 2))
                XCTAssertEqual(brush.settings, .init(radius: 2, shape: shape, axis: .y, height: 1))
                XCTAssertEqual(brush.erase, operation == .lower)
                XCTAssertFalse(BrushFootprint.lines(brush.settings).isEmpty)
                XCTAssertNil(editing.placement.hint)
                XCTAssertNil(editing.preview)
            }
        }
        session.hover(BlockRay(origin: SIMD3(8.5, 20, 2.5), direction: SIMD3(0, 1, 0)))
        await session.inspection.waitUntilIdle()
        XCTAssertNil(viewport.sceneFrame(texture: texture, camera: camera).brush)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    @MainActor func testVisibleSizeOnePaintsExactlyOneCellForEveryShape() throws {
        let model = EditingBrushModel()
        model.brushRadius = 8
        model.brushWidth = 1
        XCTAssertEqual(model.brushRadius, 0)
        XCTAssertEqual(model.brushWidth, 1)
        let center = BlockPosition(x: -17, y: 31, z: 8)
        for shape in [BrushShape.sphere, .box, .cylinder, .disk] {
            var stroke = BrushStroke(settings: BrushSettings(width: model.brushWidth, shape: shape, axis: model.brushAxis, height: model.brushHeight))
            try stroke.append(center)
            XCTAssertEqual(stroke.cells, [center], shape.rawValue)
        }
    }

    @MainActor func testVisibleWidthMatchesTheFootprintAcrossPaintEraseAndTerrainShapes() {
        let model = EditingBrushModel()
        for width in 1...33 {
            model.brushWidth = width
            for shape in BrushShape.allCases {
                for axis in BlockAxis.allCases {
                    let offsets = BrushSettings(width: model.brushWidth, shape: shape, axis: axis, height: 1).offsets
                    let horizontal = (axis.index + 1) % 3
                    XCTAssertEqual(offsets.map { $0[horizontal] }.max()! - offsets.map { $0[horizontal] }.min()! + 1, width)
                }
            }
        }
        model.brushWidth = 2
        XCTAssertEqual(model.brushWidth, 2)
        model.brushWidth = 100
        XCTAssertEqual(model.brushWidth, 33)
    }

    func testBrushStrokeAndCursorShareDiscreteSphereBoxCylinderAndDiskFootprints() throws {
        for shape in BrushShape.allCases {
            for axis in BlockAxis.allCases {
                let settings = BrushSettings(radius: 4, shape: shape, axis: axis, height: 3)
                let point = BlockPosition(x: 30, y: 50, z: 70)
                var stroke = BrushStroke(settings: settings)
                try stroke.append(point)
                let expected = Set(settings.offsets.map { BlockPosition(x: point.x + $0.x, y: point.y + $0.y, z: point.z + $0.z) })
                XCTAssertEqual(stroke.cells, expected)
                let lines = BrushFootprint.lines(settings)
                XCTAssertFalse(lines.isEmpty)
                XCTAssertEqual(lines.count % 2, 0)
                XCTAssertTrue(lines.contains { abs($0[(axis.index + 1) % 3]) >= 4 })
                for i in stride(from: 0, to: lines.count, by: 2) {
                    let d = lines[i + 1] - lines[i]
                    XCTAssertEqual(abs(d.x) + abs(d.y) + abs(d.z), 1)
                }
                if shape == .cylinder { XCTAssertEqual(Set(settings.offsets.map { $0[axis.index] }), [-1, 0, 1]) }
                if shape == .disk { XCTAssertTrue(settings.offsets.allSatisfy { $0[axis.index] == 0 }) }
            }
        }
    }

    func testSurfaceSamplesStayWithinBudgetAcrossR32WaterColumnsAndRejectCorruption() throws {
        let state = BlockState(name: "minecraft:water", properties: [:])
        let sample = MapSurfaceSample(states: Array(repeating: state, count: 8), biome: "minecraft:plains")
        let samples = MapSurfaceSamples(Array(repeating: sample, count: 256))
        XCTAssertLessThan(samples.byteCount * 3357, 16 << 20)
        XCTAssertEqual(Array(samples), Array(repeating: sample, count: 256))
        let encoded = try JSONEncoder().encode(samples)
        XCTAssertEqual(try JSONDecoder().decode(MapSurfaceSamples.self, from: encoded), samples)
        let legacy = try JSONEncoder().encode(Array(samples))
        XCTAssertEqual(try JSONDecoder().decode(MapSurfaceSamples.self, from: legacy), samples)
        XCTAssertThrowsError(try JSONDecoder().decode(MapSurfaceSamples.self, from: Data("{\"palette\":[],\"cells\":[1]}".utf8)))
    }
}
