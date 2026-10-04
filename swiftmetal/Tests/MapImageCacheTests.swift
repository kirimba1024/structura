import XCTest
@testable import Structura

@MainActor final class MapImageCacheTests: XCTestCase {
    func testReadyImageIsAvailableBeforePyramidFinishesAndZoomSelectsItsLevel() async throws {
        let cache = MapReadyCache(),frame = makeFrame(width: 256,height: 128)
        try insert(frame,in: cache)
        XCTAssertEqual(cache.statistics.entries,1)
        XCTAssertEqual(cache.layers(in: frame.region,mode: .surface,plane: 0,pixelsAcross: 256).first?.frame.imageWidth,256)
        await cache.waitUntilIdle()
        XCTAssertEqual(cache.statistics.levels,3)
        try insert(makeFrame(width: 16,height: 16,offset: 512),in: cache)
        try insert(frame,in: cache)
        XCTAssertEqual(cache.statistics.levels,4)
        let far = try XCTUnwrap(cache.layers(in: frame.region,mode: .surface,plane: 0,pixelsAcross: 64).first)
        XCTAssertEqual(far.frame.imageWidth,64)
        XCTAssertEqual(far.frame.imageHeight,32)
        XCTAssertEqual(far.frame.geometry?.bounds,frame.geometry?.bounds)
        XCTAssertTrue(far.frame.isApproximate)
        XCTAssertNil(far.frame.exactPosition(x: 0.5,z: 0.5))
        XCTAssertTrue(cache.layers(in: frame.region,mode: .cave,plane: 0,pixelsAcross: 64).isEmpty)
    }

    func testDownsamplePreservesKnownAirUnknownAndAlphaWithoutDarkFringes() throws {
        var frame = makeFrame(width: 3,height: 3)
        frame.pixels = Data(repeating: 0,count: 36)
        frame.pixels.replaceSubrange(0..<4,with: [200,100,50,255])
        frame.known?[8] = 0
        let reduced = try XCTUnwrap(MapImagePyramid.reduced(frame))
        XCTAssertEqual(reduced.width,2)
        XCTAssertEqual(reduced.height,2)
        XCTAssertEqual(Array(reduced.pixels.prefix(4)),[200,100,50,63])
        XCTAssertEqual(Array(reduced.known!),[255,255,255,0])
        XCTAssertEqual(reduced.pixels[7],0)
        XCTAssertTrue(reduced.coverage.contains { $0.x == 0 && $0.y == 0 })
        XCTAssertEqual(reduced.geometry?.bounds,frame.geometry?.bounds)
    }

    func testTexturedImageReducesTextureBeforeWorldSamples() throws {
        let frame = makeFrame(width: 16,height: 16,scale: 8)
        let levels = try MapImagePyramid.levels(frame)
        XCTAssertEqual(levels.count,1)
        XCTAssertEqual(levels[0].pixelScale,4)
        XCTAssertEqual(levels[0].geometry,frame.geometry)
        XCTAssertEqual(levels[0].known,frame.known)
        XCTAssertEqual(levels[0].depths,frame.depths)
        XCTAssertEqual(levels[0].imageWidth,64)
    }

    func testEditInvalidatesAllImageLevelsOnlyWhereDependenciesChanged() async throws {
        let cache = MapReadyCache(),near = makeFrame(width: 128,height: 128),far = makeFrame(width: 128,height: 128,offset: 1024)
        try insert(near,in: cache)
        await cache.waitUntilIdle()
        try insert(far,in: cache)
        await cache.waitUntilIdle()
        var view = DocumentView()
        view.pageDigests[ColumnAddress(x: -1,z: -1)] = [0: Data([1])]
        cache.invalidate(using: view)
        XCTAssertEqual(cache.statistics.entries,1)
        XCTAssertTrue(cache.layers(in: near.region,mode: .surface,plane: 0,pixelsAcross: 16).isEmpty)
        XCTAssertFalse(cache.layers(in: far.region,mode: .surface,plane: 0,pixelsAcross: 16).isEmpty)
        var empty = near
        empty.pixels = Data(count: near.pixels.count)
        empty.depths = Array(repeating: -1,count: near.width*near.height)
        empty.dependencies = view.dependencies(in: near.geometry!.bounds)
        try insert(empty,in: cache)
        await cache.waitUntilIdle()
        let replacement = try XCTUnwrap(cache.layers(in: near.region,mode: .surface,plane: 0,pixelsAcross: 16).last)
        XCTAssertTrue(replacement.frame.pixels.allSatisfy { $0 == 0 })
        XCTAssertFalse(replacement.frame.coverage.isEmpty)
    }

    func testMemoryLimitAndRetirementPreventLateImagesReturning() async throws {
        let cache = MapReadyCache(byteLimit: 160_000,countLimit: 2)
        for offset in [0,128,256,384] {
            try insert(makeFrame(width: 128,height: 64,offset: offset),in: cache)
            await cache.waitUntilIdle()
            XCTAssertLessThanOrEqual(cache.statistics.bytes,160_000)
            XCTAssertLessThanOrEqual(cache.statistics.entries,2)
        }
        try insert(makeFrame(width: 256,height: 128),in: cache)
        cache.reset()
        await cache.waitUntilIdle()
        await Task.yield()
        XCTAssertEqual(cache.statistics.entries,0)
    }

    func testMapReopeningHasImmediateCoverageAndStyleChangeReplacesCachedPixels() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        let maps = MapSession()
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,world: world,cache: nil,document: document,bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0,z: 0))
        maps.update(position: SIMD3(8,60,8),sideVisible: false)
        await maps.waitUntilIdle()
        let raw = try XCTUnwrap(maps.frame)
        maps.shown = true
        maps.chooseMode(.surface)
        let immediate = try XCTUnwrap(maps.frame)
        XCTAssertTrue(immediate.pixels.contains { $0 != 0 })
        XCTAssertEqual(immediate.renderID,raw.renderID)
        await maps.waitUntilIdle()
        let before = await store.statistics()
        maps.colorStyle = MapColorStyle(coloring: .height,contours: true)
        await maps.waitUntilIdle()
        let colored = try XCTUnwrap(maps.frame)
        XCTAssertEqual(colored.pixels,try maps.colorStyle.pixels(raw,height: .overworld))
        XCTAssertNotEqual(colored.renderID,raw.renderID)
        maps.colorStyle = MapColorStyle()
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID,raw.renderID)
        let after = await store.statistics()
        XCTAssertEqual(after.reads,before.reads)
        XCTAssertEqual(after.decodes,before.decodes)
        await maps.retire().value
        XCTAssertNil(maps.frame)
    }

    private func insert(_ frame: MapFrame,in cache: MapReadyCache) throws {
        let image = try XCTUnwrap(PixelImage.rgba(frame.pixels,width: frame.imageWidth,height: frame.imageHeight))
        cache.insert(frame,image: image)
    }

    private func makeFrame(width: Int,height: Int,scale: Int = 1,offset: Int = 0) -> MapFrame {
        let bounds = BlockSelection(BlockPosition(x: offset-16,y: 0,z: offset-16),BlockPosition(x: offset+width-17,y: 15,z: offset+height-17))
        let geometry = MapGeometry(bounds: bounds,projection: .top,mode: .surface,plane: 0)
        let known = Data(repeating: 255,count: width*height)
        return MapFrame(origin: bounds.lower.column,width: width,pixels: Data(repeating: 255,count: width*height*scale*scale*4),loaded: 1,total: 1,
                        geometry: geometry,depths: Array(repeating: 0,count: width*height),pixelScale: scale,known: known,
                        coverage: MapCoverage.rectangles(known,width: width,height: height),dependencies: DocumentView().dependencies(in: bounds))
    }
}
