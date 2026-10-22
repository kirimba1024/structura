import Analysis
import Editing
import Voxel
import Meshing
import MapsCore
import WorldModel
import Rendering
import Metal
@testable import WorldModel
import XCTest
@testable import Shell

final class BrushFootprintTests: XCTestCase {
    @MainActor func testTerrainHoverReachesTheFrameAsAGroundFootprintAndNeverAPaintEdit() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        editing.brushModel.brushShape = .disk; editing.brushModel.brushRadius = 2
        editing.brushModel.placeBlocks = true
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0,y: 0,width: 800,height: 600)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let texture = try XCTUnwrap(device.makeTexture(descriptor: MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,width: 800,height: 600,mipmapped: false)))
        let camera = CameraSnapshot(position: SIMD3(12,12,12),forward: SIMD3(-0.5,-0.7,-0.5),aspect: 4/3,inputAt: nil)
        session.hover(fixture.ray(8.5)); await session.inspection.waitUntilIdle()
        XCTAssertEqual(editing.brushHoverPoint,.init(x: 8,y: 1,z: 2))
        for operation in [BrushOperation.raise,.lower,.level,.smooth] {
            editing.brushModel.brushOperation = operation
            for shape in [BrushShape.disk,.square] {
                editing.brushModel.terrainShape = shape
                var ray = fixture.ray(8.5); ray.terrain = true
                session.hover(ray); await session.inspection.waitUntilIdle()
                let brush = try XCTUnwrap(viewport.sceneFrame(texture: texture,camera: camera).brush)
                XCTAssertEqual(brush.center,.init(x: 8,y: 0,z: 2))
                XCTAssertEqual(brush.settings,.init(radius: 2,shape: shape,axis: .y,height: 1))
                XCTAssertEqual(brush.erase,operation == .lower)
                XCTAssertFalse(BrushFootprint.lines(brush.settings).isEmpty)
                XCTAssertNil(editing.placement.hint)
                XCTAssertNil(editing.preview)
            }
        }
        session.hover(BlockRay(origin: SIMD3(8.5,20,2.5),direction: SIMD3(0,1,0)))
        await session.inspection.waitUntilIdle()
        XCTAssertNil(viewport.sceneFrame(texture: texture,camera: camera).brush)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(try Data(contentsOf: fixture.file),original)
        await session.shutdown()
    }

    @MainActor func testVisibleSizeOnePaintsExactlyOneCellForEveryShape() throws {
        let model = EditingBrushModel()
        model.brushRadius = 8
        model.brushSize = 1
        XCTAssertEqual(model.brushRadius,0)
        XCTAssertEqual(model.brushSize,1)
        let center = BlockPosition(x: -17,y: 31,z: 8)
        for shape in [BrushShape.sphere,.box,.cylinder,.disk] {
            var stroke = BrushStroke(settings: BrushSettings(radius: model.brushRadius,shape: shape,axis: model.brushAxis,height: model.brushHeight))
            try stroke.append(center)
            XCTAssertEqual(stroke.cells,[center],shape.rawValue)
        }
    }

    func testBrushStrokeAndCursorShareDiscreteSphereBoxCylinderAndDiskFootprints() throws {
        for shape in BrushShape.allCases { for axis in BlockAxis.allCases {
            let settings = BrushSettings(radius: 4,shape: shape,axis: axis,height: 3)
            let point = BlockPosition(x: 30,y: 50,z: 70)
            var stroke = BrushStroke(settings: settings)
            try stroke.append(point)
            let expected = Set(settings.offsets.map { BlockPosition(x: point.x+$0.x,y: point.y+$0.y,z: point.z+$0.z) })
            XCTAssertEqual(stroke.cells,expected)
            let lines = BrushFootprint.lines(settings)
            XCTAssertFalse(lines.isEmpty)
            XCTAssertEqual(lines.count%2,0)
            XCTAssertTrue(lines.contains { abs($0[(axis.index+1)%3]) >= 4 })
            for i in stride(from: 0,to: lines.count,by: 2) {
                let d = lines[i+1]-lines[i]
                XCTAssertEqual(abs(d.x)+abs(d.y)+abs(d.z),1)
            }
            if shape == .cylinder { XCTAssertEqual(Set(settings.offsets.map { $0[axis.index] }),[-1,0,1]) }
            if shape == .disk { XCTAssertTrue(settings.offsets.allSatisfy { $0[axis.index] == 0 }) }
        } }
    }

    func testPackingMaximizesReadableScaleWithoutOverlapOrStretch() {
        let dimensions = [SIMD2(3,20),SIMD2(3,2),SIMD2(20,2),SIMD2(3,20),SIMD2(3,2),SIMD2(20,2)]
        let bounds = SIMD2<Double>(288,200)
        let tiles = ProjectionPacking.fit(dimensions,in: bounds)
        XCTAssertEqual(tiles.count,6)
        XCTAssertEqual(Set(tiles.map(\.index)).count,6)
        XCTAssertGreaterThan(tiles[0].scale,3.5)
        for tile in tiles {
            XCTAssertGreaterThanOrEqual(tile.origin.x,0); XCTAssertGreaterThanOrEqual(tile.origin.y,0)
            XCTAssertLessThanOrEqual(tile.origin.x+tile.size.x,bounds.x+0.0001)
            XCTAssertLessThanOrEqual(tile.origin.y+tile.size.y,bounds.y+0.0001)
            for other in tiles where other.index != tile.index {
                let separated = tile.origin.x+tile.size.x <= other.origin.x || other.origin.x+other.size.x <= tile.origin.x || tile.origin.y+tile.size.y <= other.origin.y || other.origin.y+other.size.y <= tile.origin.y
                XCTAssertTrue(separated)
            }
        }
    }

    func testSurfaceSamplesStayWithinBudgetAcrossR32WaterColumnsAndRejectCorruption() throws {
        let state = BlockState(name: "minecraft:water",properties: [:])
        let sample = MapSurfaceSample(states: Array(repeating: state,count: 8),biome: "minecraft:plains")
        let samples = MapSurfaceSamples(Array(repeating: sample,count: 256))
        XCTAssertLessThan(samples.byteCount*3357,16 << 20)
        XCTAssertEqual(Array(samples),Array(repeating: sample,count: 256))
        let encoded = try JSONEncoder().encode(samples)
        XCTAssertEqual(try JSONDecoder().decode(MapSurfaceSamples.self,from: encoded),samples)
        let legacy = try JSONEncoder().encode(Array(samples))
        XCTAssertEqual(try JSONDecoder().decode(MapSurfaceSamples.self,from: legacy),samples)
        XCTAssertThrowsError(try JSONDecoder().decode(MapSurfaceSamples.self,from: Data("{\"palette\":[],\"cells\":[1]}".utf8)))
    }
}
