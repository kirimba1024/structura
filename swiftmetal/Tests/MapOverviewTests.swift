import XCTest
import CryptoKit
@testable import Structura

final class MapOverviewTests: XCTestCase {
    func testSurfaceOverviewOutsideTheCameraAreaReusesDiskCache() async throws {
        if let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_WORLD"] { try await measureWorld(URL(fileURLWithPath: path)) }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        let catalog = try AnvilReader(world: world).mapCatalog()
        XCTAssertEqual(Set(catalog.keys),[ColumnAddress(x: 0,z: 0)])
        let firstFrames = OverviewFrames()
        let first = MapOverview(store: WorldStore(world: world),materials: materials,height: .overworld,world: world,cache: world.appendingPathComponent("cache")) { frames in firstFrames.frames = frames }
        await first.start(near: ColumnAddress(x: 500,z: 500),view: DocumentView())
        await first.waitForFirstFrame()
        let initial = await firstFrames.frames
        XCTAssertEqual(initial.count,1)
        for frame in initial {
            XCTAssertEqual(frame.loaded,frame.total)
            XCTAssertTrue(stride(from: 3,to: frame.pixels.count,by: 4).contains { frame.pixels[$0] == 255 })
            XCTAssertLessThanOrEqual(frame.imageWidth,1024); XCTAssertLessThanOrEqual(frame.imageHeight,1024)
        }
        await first.waitUntilIdle()
        await first.waitForCache()
        await first.stop()
        let secondFrames = OverviewFrames(),store = WorldStore(world: world)
        let second = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: world.appendingPathComponent("cache")) { frames in secondFrames.frames = frames }
        var updatedView = DocumentView(); updatedView.revision = 17
        await second.start(near: ColumnAddress(x: -500,z: -500),view: updatedView)
        await second.waitForFirstFrame()
        let restored = await secondFrames.frames,statistics = await store.statistics()
        XCTAssertEqual(restored.map(\.pixels),initial.map(\.pixels))
        XCTAssertTrue(restored.allSatisfy { $0.revision == 17 },"Cached pixels must belong to the current document revision")
        XCTAssertEqual(statistics.reads,0,"Warm overview must not reread or decode chunk payloads")
        await second.stop()
    }

    func testSurfacePreservesAOneBlockRiverAndAveragesEveryContributingBlock() throws {
        let address = ColumnAddress(x: -1,z: -1)
        let land = BlockState(name: "minecraft:stone",properties: [:]),water = BlockState(name: "minecraft:water",properties: [:])
        var indices = [UInt16](repeating: 0,count: 4096)
        for z in 0..<16 { for x in 0..<16 { indices[x+z*16] = x == z ? 2 : 1 } }
        let column = ChunkColumn(address: address,dataVersion: 3955,sections: [0:SectionPage(y: 0,palette: [BlockFill.air,land,water],indices: indices)],sourceBytes: 0,fingerprint: 0)
        let textures = [TexturePixels(name: "stone",rgba: (0..<256).flatMap { _ in [UInt8(20),180,40,255] }),
            TexturePixels(name: "water",rgba: (0..<256).flatMap { _ in [UInt8(20),40,220,255] })]
        let materials = MaterialLibrary(textures: textures,layers: ["stone":0,"water":1])
        var colors: [BlockState: UInt32] = [:]
        let summary = MapOverviewColumn.build(column,materials: materials,colors: &colors,includeVolume: false)
        let surface = try XCTUnwrap(summary.surface)
        XCTAssertEqual(surface.count,256)
        XCTAssertNotEqual(surface[0],surface[1])
        for z in 0..<16 { XCTAssertEqual(surface[z+z*16],surface[0]) }
        let bounds = BlockSelection(BlockPosition(x: -16,y: 0,z: -16),BlockPosition(x: -1,y: 15,z: -1))
        for step in [1,2,3,4,8] {
            let geometry = MapGeometry(bounds: bounds,projection: .top,mode: .surface,plane: 0,step: step)
            let atlas = MapOverviewAtlas(points: [address],height: WorldHeight(minimum: 0,height: 16),geometry: geometry)
            atlas.install(summary,sample: MapOverviewSample(address: address,lower: address,size: 1))
            let frame = try XCTUnwrap(atlas.frames(loaded: 1,total: 1).first)
            XCTAssertTrue(frame.known!.allSatisfy { $0 == 255 })
            for y in 0..<geometry.height { for x in 0..<geometry.width {
                var sum = SIMD3<UInt32>.zero,count: UInt32 = 0
                for z in y*step..<min(16,(y+1)*step) { for bx in x*step..<min(16,(x+1)*step) {
                    let value = surface[bx+z*16]
                    sum &+= SIMD3(value & 255,value >> 8 & 255,value >> 16 & 255)
                    count += 1
                } }
                let pixel = (x+y*geometry.width)*4
                XCTAssertEqual(frame.pixels[pixel],UInt8(sum.x/count))
                XCTAssertEqual(frame.pixels[pixel+1],UInt8(sum.y/count))
                XCTAssertEqual(frame.pixels[pixel+2],UInt8(sum.z/count))
                XCTAssertEqual(frame.depths?[x+y*geometry.width],15)
            } }
        }
    }

    func testZoomedMapRefinesPastTheOld192PixelLimitWithoutRereadingTiles() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world),frames = OverviewFrames()
        let materials = MaterialLibrary(textures: [],layers: [:])
        let overview = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        let map = WorldMap(store: store,materials: materials) { frame in frames.frames = [frame] }
        await map.useOverview(overview)
        await map.update(center: ColumnAddress(x: 0,z: 0),radius: 31.5,slice: nil,view: DocumentView(),revision: 1,detailed: true)
        await map.waitUntilIdle()
        let published = await frames.frames
        let frame = try XCTUnwrap(published.first)
        XCTAssertEqual(frame.width,1024)
        XCTAssertEqual(frame.geometry?.step,1)
        let reads = await store.statistics().reads
        await map.update(center: ColumnAddress(x: 0,z: 0),radius: 32,slice: nil,view: DocumentView(),revision: 2,detailed: true)
        await map.waitUntilIdle()
        let after = await store.statistics().reads
        XCTAssertEqual(after,reads)
        await map.finish(); await overview.stop()
    }

    func testCorruptOverviewBoundsAreRejectedBeforeDimensionArithmetic() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let disk = TerrainDiskCache(directory: directory,byteLimit: 1 << 20),key = Data([1])
        let bounds = BlockSelection(BlockPosition(x: Int.min,y: 0,z: 0),BlockPosition(x: Int.max,y: 1,z: 1))
        let images = MapProjection.allCases.map { MapOverviewSnapshot.Image(bounds: bounds,projection: $0,step: 4,pixels: Data(),depths: nil) }
        XCTAssertTrue(try disk.write(PropertyListEncoder().encode(MapOverviewSnapshot(images: images)),key: key))
        XCTAssertNil(try MapOverviewSnapshot.read(disk,key: key,total: 1))
    }

    func testCorruptOverviewColumnIsRebuiltFromTheWorld() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        let map = MapOverview(store: WorldStore(world: world),materials: materials,height: .overworld,world: world,cache: world.appendingPathComponent("cache")) { _ in }
        let address = ColumnAddress(x: 0,z: 0),stamp = try XCTUnwrap(AnvilReader(world: world).mapCatalog()[address])
        let key = Data(SHA256.hash(data: await map.identity+Data("0,0".utf8)+stamp))
        let storedDisk = await map.disk
        let disk = try XCTUnwrap(storedDisk)
        let corrupt = MapOverviewColumn(address: address,sections: [0:[0xffffffff]])
        XCTAssertTrue(try disk.write(PropertyListEncoder().encode(corrupt),key: key))
        let result = await map.summary(address,stamp: stamp,view: DocumentView(),colors: [:])
        XCTAssertEqual(result.column?.surface?.count,256)
        await map.stop()
    }

    func testUngeneratedColumnsStayUnknownAndDoNotPreventOverviewCacheReuse() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 0,z: 0)
        let root = NBT.compound(["DataVersion":.int(3955),"xPos":.int(0),"zPos":.int(0),"Status":.string("minecraft:structure_starts")])
        XCTAssertThrowsError(try AnvilReader.column(root,address: address,sourceBytes: 0,fingerprint: 0)) { error in
            guard case WorldError.notGenerated = error else { return XCTFail("Expected an ungenerated column") }
        }
        try AnvilWriter.write([address:NBTWriter.encode(root)],to: world.appendingPathComponent("region"))
        let materials = MaterialLibrary(textures: [],layers: [:]),cache = world.appendingPathComponent("cache")
        for attempt in 0..<2 {
            let frames = OverviewFrames(),store = WorldStore(world: world)
            let map = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: cache) { frames.frames = $0 }
            await map.start(near: address,view: DocumentView())
            await map.waitUntilIdle(); await map.waitForCache()
            let values = await frames.frames,statistics = await store.statistics(),failures = await map.failedReads
            let frame = try XCTUnwrap(values.first)
            XCTAssertTrue(frame.isComplete)
            XCTAssertTrue(try XCTUnwrap(frame.known).allSatisfy { $0 == 0 })
            XCTAssertTrue(frame.pixels.allSatisfy { $0 == 0 })
            XCTAssertEqual(failures,0)
            XCTAssertEqual(statistics.reads,attempt == 0 ? 1 : 0)
            await map.stop()
        }
    }

    private func measureWorld(_ world: URL) async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("structura-map-benchmark-"+UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: cache) }
        let materials = try MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let location = try AnvilReader(world: world).location()
        let count = try AnvilReader(world: world).mapCatalog().count
        var measurements: [[String: Any]] = []
        for attempt in 0..<2 {
            let finished = expectation(description: "Whole world overview"),frames = OverviewFrames(),store = WorldStore(world: world)
            let start = Date()
            let map = MapOverview(store: store,materials: materials,height: .overworld,world: world,cache: cache) { value in
                frames.frames = value
                if let frame = value.first,frame.loaded == frame.total { finished.fulfill() }
            }
            await map.start(near: ColumnAddress(x: Int(floor(location.position.x/16)),z: Int(floor(location.position.z/16))),view: DocumentView())
            await map.waitForFirstFrame()
            let first = Date().timeIntervalSince(start)
            await fulfillment(of: [finished],timeout: 300)
            await map.waitUntilIdle()
            let elapsed = Date().timeIntervalSince(start),stats = await store.statistics(),value = await frames.frames
            let failedReads = await map.failedReads
            measurements.append(["attempt":attempt,"firstSeconds":first,"totalSeconds":elapsed,"savedColumns":count,"reads":stats.reads,"bytes":stats.bytes,"failedReads":failedReads,"complete":value.first?.isComplete ?? false])
            XCTAssertEqual(value.count,1)
            if attempt == 1,value.first?.isComplete == true { XCTAssertEqual(stats.reads,0); XCTAssertLessThan(elapsed,3) }
            await map.waitForCache()
            await map.stop()
        }
        if let output = ProcessInfo.processInfo.environment["STRUCTURA_MAP_REPORT"] {
            try JSONSerialization.data(withJSONObject: measurements,options: [.prettyPrinted,.sortedKeys]).write(to: URL(fileURLWithPath: output))
        }
    }

    func testOverviewWorkIsBoundedByResolutionRatherThanWorldArea() {
        let points = (0..<512).flatMap { z in (0..<512).map { ColumnAddress(x: $0,z: z) } }
        let passes = MapOverviewPlan.passes(points)
        XCTAssertEqual(passes.map(\.count),[64,1024,16384])
        let early = MapOverviewPlan.passes(points,resolutions: [32])
        XCTAssertEqual(early.last?.count,1024)
        XCTAssertGreaterThan(early.last!.first!.size,passes.last!.first!.size)
        XCTAssertEqual(passes.last?.first?.size,4)
        for pass in passes { for sample in pass {
            XCTAssertGreaterThanOrEqual(sample.address.x,sample.lower.x)
            XCTAssertLessThan(sample.address.x,sample.lower.x+sample.size)
            XCTAssertGreaterThanOrEqual(sample.address.z,sample.lower.z)
            XCTAssertLessThan(sample.address.z,sample.lower.z+sample.size)
        } }
    }

    func testEveryProjectionKeepsTheZoomAnchorAndPanInWorldCoordinates() {
        for projection in MapProjection.allCases {
            let region = MapViewRegion(center: SIMD3(-320,70,546),span: 272,projection: projection)
            let anchor = SIMD2(0.2,0.8),target = region.position(anchor)
            let zoomed = region.zoomed(by: 0.125,at: anchor)
            XCTAssertEqual(zoomed.span,2176)
            for axis in 0..<3 { XCTAssertEqual(zoomed.position(anchor)[axis],target[axis],accuracy: 0.00001) }
            let shifted = MapViewRegion(center: zoomed.panned(SIMD2(0.25,-0.1)),span: zoomed.span,projection: projection)
            let unit = shifted.coordinates(zoomed.center)
            XCTAssertEqual(unit.x,0.75,accuracy: 0.00001); XCTAssertEqual(unit.y,0.4,accuracy: 0.00001)
            if projection.depthAxis != 1 { XCTAssertEqual(shifted.span,2176,"World height must not clamp the side-view scale") }
        }
    }

    func testCoarseSamplesKeepAllWorldEdgesVisible() {
        let point = ColumnAddress(x: -1,z: 1)
        let column = MapOverviewColumn(address: point,sections: [:],surface: Array(repeating: 0xff55aa55,count: 256),heights: Array(repeating: 15,count: 256))
        let atlas = MapOverviewAtlas(points: [point],height: WorldHeight(minimum: 0,height: 16))
        atlas.install(column,sample: MapOverviewSample(address: point,lower: ColumnAddress(x: -8,z: 0),size: 8))
        for frame in atlas.frames(loaded: 1,total: 1) {
            XCTAssertTrue(stride(from: 3,to: frame.pixels.count,by: 4).allSatisfy { frame.pixels[$0] == 255 },frame.geometry!.projection.rawValue)
        }
    }

    func testCoarseCavesAndSlicesKeepTheirPlaneAndFindTheFloor() throws {
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        var indices = [UInt32](repeating: 0,count: 4096)
        for y in 4..<8 { for z in 4..<8 { for x in 4..<8 { indices[x+z*16+y*256] = 1 } } }
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 16),palette: [stone,BlockFill.air],indices: indices,objects: [])
        let column = try XCTUnwrap(value.columns().values.first)
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        var colors: [BlockState: UInt32] = [:]
        let summary = MapOverviewColumn.build(column,materials: materials,colors: &colors)
        let bounds = BlockSelection(BlockPosition(x: 0,y: 0,z: 0),BlockPosition(x: 15,y: 15,z: 15))
        for mode in [MapMode.cave,.auto] {
            let geometry = MapGeometry(bounds: bounds,projection: .top,mode: mode,plane: 7,step: 4)
            let result = try MapOverviewProjection.build(geometry,columns: [column.address:summary],check: {})
            XCTAssertEqual(result.depths[5],12)
            XCTAssertEqual(geometry.position(x: 1,y: 1,depth: Int(result.depths[5])).y,3)
        }
        let geometry = MapGeometry(bounds: bounds,projection: .top,mode: .slice,plane: 6,step: 4)
        let result = try MapOverviewProjection.build(geometry,columns: [column.address:summary],check: {})
        XCTAssertEqual(result.depths[5],-1)
        XCTAssertEqual(result.depths[0],9)
        XCTAssertEqual(MapOverviewProjection.columns(geometry),[column.address])
    }

    func testCancelledProjectionReleasesTheComputeQueue() async throws {
        let pool = WorkPool(name: "Map cancellation test",count: 1)
        let started = expectation(description: "Projection started")
        let task = Task {
            try await pool.runCancellable { check in
                started.fulfill()
                while true { try check() }
            }
        }
        await fulfillment(of: [started],timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Expected cancellation") } catch is CancellationError {} catch { XCTFail(error.localizedDescription) }
        let ready = expectation(description: "New projection runs")
        Task { _ = try? await pool.run { ready.fulfill() } }
        await fulfillment(of: [ready],timeout: 2)
    }

    func testOverviewSliceSamplesTheRequestedLayerRatherThanANearbyBlock() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let address = ColumnAddress(x: 64,z: -64)
        let stone = BlockState(name: "minecraft:stone",properties: [:])
        var indices = [UInt16](repeating: 0,count: 4096)
        for i in 256..<512 { indices[i] = 1 }
        let column = ChunkColumn(address: address,dataVersion: 3955,
            sections: [0: SectionPage(y: 0,palette: [BlockFill.air,stone],indices: indices)],sourceBytes: 0,fingerprint: 0)
        let view = DocumentView(created: [address:column])
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: Array(repeating: 255,count: 1024))],layers: ["stone":0])
        let overview = MapOverview(store: WorldStore(world: world),materials: materials,height: .overworld,world: world,cache: nil) { _ in }
        let bounds = BlockSelection(BlockPosition(x: 1024,y: 0,z: -1024),BlockPosition(x: 1039,y: 15,z: -1009))
        for plane in 0...2 {
            let geometry = MapGeometry(bounds: bounds,projection: .top,mode: .slice,plane: plane,step: 4)
            let result = await overview.project(geometry,view: view,revision: 1)
            let frame = try XCTUnwrap(result)
            XCTAssertEqual(try XCTUnwrap(frame.depths).filter { $0 >= 0 }.count,plane == 1 ? 16 : 0)
            XCTAssertEqual(frame.known,Data(repeating: 255,count: 16))
        }
        await overview.stop()
    }
}

@MainActor private final class OverviewFrames {
    var frames: [MapFrame] = []
}
