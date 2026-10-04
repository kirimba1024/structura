import XCTest
@testable import Structura

final class MapCoverageTests: XCTestCase {
    func testKnownEmptyColumnReplacesTheCoarseParentWithoutErasingUnknownNeighbors() throws {
        let points = (0..<4).flatMap { z in (0..<4).map { ColumnAddress(x: $0,z: z) } }
        let height = WorldHeight(minimum: 0,height: 16)
        let parent = MapOverviewAtlas(points: points,height: height)
        let occupied = MapOverviewColumn(address: points[0],sections: [:],surface: Array(repeating: 0xff55aa55,count: 256),heights: Array(repeating: 15,count: 256))
        parent.install(occupied,sample: MapOverviewSample(address: points[0],lower: points[0],size: 4))
        let child = MapOverviewAtlas(points: points,height: height,fallback: parent.frames(loaded: 1,total: 2))
        child.install(MapOverviewColumn(address: points[0],sections: [:],surface: Array(repeating: 0,count: 256),heights: Array(repeating: Int32.min,count: 256)),sample: MapOverviewSample(address: points[0],lower: points[0],size: 1))
        for direction in [MapProjection.top] {
            let frame = try XCTUnwrap(child.frames(loaded: 2,total: 2).first { $0.geometry?.projection == direction })
            for y in 0..<frame.height { for x in 0..<frame.width {
                let i = x+y*frame.width
                if x < 16,y < 16 { XCTAssertEqual(frame.pixels[i*4+3],0); XCTAssertEqual(frame.depths?[i],-1) }
                else { XCTAssertEqual(frame.pixels[i*4+3],255); XCTAssertGreaterThanOrEqual(frame.depths![i],0) }
            } }
        }
    }
    func testUnresolvedRefinementKeepsParentPixelsAndDepths() throws {
        let points = (0..<4).flatMap { z in (0..<4).map { ColumnAddress(x: $0,z: z) } }
        let height = WorldHeight(minimum: 0,height: 16)
        let parent = MapOverviewAtlas(points: points,height: height)
        let column = MapOverviewColumn(address: points[0],sections: [:],surface: Array(repeating: 0xff55aa55,count: 256),heights: Array(repeating: 15,count: 256))
        parent.install(column,sample: MapOverviewSample(address: points[0],lower: points[0],size: 4))
        let before = parent.frames(loaded: 1,total: 2)
        let child = MapOverviewAtlas(points: points,height: height,fallback: before)
        let refined = MapOverviewColumn(address: points[0],sections: [:],surface: Array(repeating: 0xffaa5555,count: 256),heights: Array(repeating: 7,count: 256))
        child.install(refined,sample: MapOverviewSample(address: points[0],lower: points[0],size: 1))
        for frame in child.frames(loaded: 2,total: 2) {
            let previous = try XCTUnwrap(before.first { $0.geometry == frame.geometry })
            for i in frame.depths!.indices where frame.pixels[i*4..<i*4+4] == previous.pixels[i*4..<i*4+4] {
                XCTAssertEqual(frame.depths![i],previous.depths![i])
            }
            XCTAssertTrue(stride(from: 3,to: frame.pixels.count,by: 4).allSatisfy { frame.pixels[$0] == 255 })
        }
    }

    func testOverviewSummaryCannotDropASingleOccupiedVoxelInAnyCell() {
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        let materials = MaterialLibrary(textures: [],layers: [:])
        for offset in 0..<64 {
            var indices = [UInt16](repeating: 0,count: 4096)
            for y in 0..<4 { for z in 0..<4 { for x in 0..<4 {
                let dx = offset & 3,dz = offset>>2 & 3,dy = offset>>4
                indices[x*4+dx+(z*4+dz)*16+(y*4+dy)*256] = 1
            } } }
            let page = SectionPage(y: -1,palette: [BlockFill.air,stone],indices: indices)
            let column = ChunkColumn(address: ColumnAddress(x: -2,z: -3),dataVersion: 3955,sections: [-1:page],sourceBytes: 0,fingerprint: 0)
            var colors: [BlockState: UInt32] = [:]
            let summary = MapOverviewColumn.build(column,materials: materials,colors: &colors)
            XCTAssertTrue(summary.sections[-1]!.allSatisfy { $0 != 0 },"Offset \(offset)")
        }
    }

    func testOverviewPassesOnlyEraseCoverageForKnownEmptyColumns() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_AUDIT_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let materials = try path == nil ? MaterialLibrary(textures: [],layers: [:]) : MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let completed = expectation(description: "Overview complete"),values = CoverageFrames(),start = Date()
        let map = MapOverview(store: WorldStore(world: world),materials: materials,height: .overworld,world: world,cache: nil) { frames in
            values.passes.append(frames); values.seconds.append(Date().timeIntervalSince(start))
            if !values.completed,frames.first?.loaded == frames.first?.total {
                values.completed = true
                completed.fulfill()
            }
        }
        await map.start(near: ColumnAddress(x: -24,z: -24),view: DocumentView())
        await fulfillment(of: [completed],timeout: 240)
        let passes = await values.passes,seconds = await values.seconds
        for index in passes.indices {
            for frame in passes[index] {
                XCTAssertNotNil(PixelImage.rgba(frame.pixels,width: frame.imageWidth,height: frame.imageHeight))
                if index > 0 {
                    let before = try XCTUnwrap(passes[index-1].first { $0.geometry == frame.geometry })
                    for pixel in stride(from: 3,to: frame.pixels.count,by: 4) where before.pixels[pixel] == 255 {
                        if frame.pixels[pixel] == 0 {
                            XCTAssertTrue(try knownEmpty(frame,pixel: pixel/4,world: world),"Unknown coverage erased at pass \(index), pixel \(pixel)")
                        } else { XCTAssertEqual(frame.pixels[pixel],255,"Pass \(index), pixel \(pixel)") }
                    }
                }
                if path != nil,frame.geometry?.projection == .top {
                    try ExportImages.png([UInt8](frame.pixels),width: frame.imageWidth,height: frame.imageHeight).write(to: URL(fileURLWithPath: "/tmp/structura-map-pass-\(index).png"))
                }
            }
        }
        if path != nil { try String(describing: seconds).write(toFile: "/tmp/structura-map-audit-seconds.txt",atomically: true,encoding: .utf8) }
        await map.start(near: ColumnAddress(x: -24,z: -24),view: DocumentView(),publishProgress: false)
        await map.waitUntilIdle()
        let refreshed = await values.passes.last
        XCTAssertEqual(refreshed?.map(\.pixels),passes.last?.map(\.pixels))
        XCTAssertEqual(refreshed?.map(\.depths),passes.last?.map(\.depths))
        await map.stop()
    }

    private func knownEmpty(_ frame: MapFrame,pixel: Int,world: URL) throws -> Bool {
        guard let geometry = frame.geometry,geometry.projection.depthAxis == 1,geometry.step <= 16 else { return false }
        let point = geometry.position(x: pixel%geometry.width,y: pixel/geometry.width,depth: 0)
        guard let column = try AnvilReader(world: world).read(point.column) else { return false }
        for page in column.sections.values {
            for y in 0..<16 where (geometry.low.y...geometry.high.y).contains(page.y*16+y) {
                for z in point.z..<point.z+geometry.step { for x in point.x..<point.x+geometry.step {
                    let state = page.state(x & 15,y,z & 15)
                    if !state.isAir && !state.isOmitted { return false }
                } }
            }
        }
        return true
    }
}

@MainActor private final class CoverageFrames {
    var passes: [[MapFrame]] = []
    var seconds: [Double] = []
    var completed = false
}
