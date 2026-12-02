import Concurrency
import Diagnostics
import MapsCore
import Meshing
import Metal
import Rendering
import Synchronization
import Voxel
import WorldModel
import XCTest

@testable import Maps
@testable import Shell
@testable import WorldModel

final class MapTextureUpdateTests: XCTestCase {
    @MainActor func testBackgroundUploadPreparationPreservesTheDisplayedImageUntilInstallAndRejectsStaleWork() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let first = frame(width: 32, height: 16)
        let original = try renderer.snapshot(frame: first, region: first.region, width: 128, height: 64)
        let source = renderer.uploadSource
        var second = first
        second.renderID = UUID()
        second.textures = MapTextureGrid(indices: Array(repeating: 1, count: 512), tiles: [tile(180)])
        var state = renderer.textureState
        let update = try state.update(second)
        let preparedState = state
        let onMain = Mutex(false)
        let worker = WorkPool(name: "Map upload preparation test", count: 1)
        let upload = try await worker.runCancellable { check in
            try source.prepare(update, state: preparedState) {
                onMain.withLock { $0 = $0 || Thread.isMainThread }
                try check()
            }
        }
        XCTAssertFalse(onMain.withLock { $0 })
        XCTAssertEqual(renderer.textureState.renderID, first.renderID)
        XCTAssertEqual(renderer.uploads, 1)
        XCTAssertEqual(try renderer.snapshot(frame: first, region: first.region, width: 128, height: 64).pixels, original.pixels)
        try renderer.install(upload)
        let actual = try renderer.snapshot(frame: second, region: second.region, width: 128, height: 64)
        let expected = try MapMetalRenderer(device: device).snapshot(frame: second, region: second.region, width: 128, height: 64)
        XCTAssertEqual(actual.pixels, expected.pixels)
        XCTAssertNotEqual(actual.pixels, original.pixels)
        XCTAssertThrowsError(try renderer.install(upload))
        XCTAssertEqual(renderer.textureState.renderID, second.renderID)
        XCTAssertEqual(renderer.uploads, 2)
        XCTAssertEqual(try renderer.snapshot(frame: second, region: second.region, width: 128, height: 64).pixels, actual.pixels)
    }

    func testCancellingStagingCopyLeavesTextureAndDisplayedRevisionUntouched() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        let first = frame(width: 16, height: 16)
        let original = try renderer.snapshot(frame: first, region: first.region, width: 64, height: 64)
        var next = first
        next.renderID = UUID()
        next.pixels = Data(repeating: 200, count: first.pixels.count)
        var state = renderer.textureState
        let update = try state.update(next)
        let checks = Mutex(0)
        XCTAssertThrowsError(
            try renderer.uploadSource.prepare(update, state: state) {
                let count = checks.withLock {
                    $0 += 1
                    return $0
                }
                if count == 6 { throw CancellationError() }
            }
        ) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(renderer.textureState.renderID, first.renderID)
        XCTAssertEqual(renderer.uploads, 1)
        XCTAssertEqual(try renderer.snapshot(frame: first, region: first.region, width: 64, height: 64).pixels, original.pixels)
        try renderer.install(renderer.uploadSource.prepare(update, state: state))
        XCTAssertEqual(renderer.textureState.renderID, next.renderID)
    }

    func testIncrementalAssemblyFeedsPartialGPUUploadsAndPreservesEveryOtherTile() throws {
        let geometry = try XCTUnwrap(frame(width: 32, height: 16).geometry)
        let parts = (0..<2).map { index in
            let lower = geometry.bounds.lower + SIMD3(index * 16, 0, 0)
            let part = MapGeometry(bounds: BlockSelection(lower, lower + SIMD3(15, 15, 0)), projection: .north, mode: .slice, plane: lower.z)
            let image = tile(UInt8(80 + index * 20))
            return (
                part,
                MapRasterProduct(
                    raster: ProjectedMap(pixels: Data(image.pixels), depths: Array(repeating: 0, count: 256)),
                    textures: MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [image]))
            )
        }
        var product = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        for red in [UInt8(80), 180, 0, 80] {
            var updated = parts
            let image = tile(red)
            updated[0].1 = MapRasterProduct(
                raster: ProjectedMap(pixels: Data(image.pixels), depths: Array(repeating: 0, count: 256)),
                textures: MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [image]))
            product = try MapRasterAssembly.build(updated, geometry: geometry, previous: product, check: {})
            var next = MapFrame(
                origin: geometry.bounds.lower.column, width: geometry.width, pixels: product.raster.pixels, loaded: 2, total: 2,
                geometry: geometry, depths: product.raster.depths, textures: product.textures, known: product.raster.known)
            next.rasterLayout = product.layout
            let hadFrame = renderer.uploads > 0
            let actual = try renderer.snapshot(frame: next, region: next.region, width: 128, height: 64)
            let expected = try MapMetalRenderer(device: device).snapshot(frame: next, region: next.region, width: 128, height: 64)
            XCTAssertEqual(actual.pixels, expected.pixels)
            if hadFrame {
                XCTAssertLessThanOrEqual(renderer.lastUploadBytes, 2560)
                XCTAssertEqual(renderer.textureAllocations, 3)
            }
        }
    }

    @MainActor func testChangingProjectionOrModeHidesThePreviousImageUntilTheNewOneIsReady() async throws {
        let view = MapMetalView()
        let first = frame(width: 32, height: 16)
        view.update(first, region: first.region) { _ in }
        await view.waitUntilIdle()
        XCTAssertEqual(view.displayedFrame?.renderID, first.renderID)
        for direction in OrthographicProjection.allCases {
            var next = frame(width: 32, height: 16, projection: direction)
            for mode in [MapMode.projection, .slice] {
                let geometry = try XCTUnwrap(next.geometry)
                next.renderID = UUID()
                next.geometry = MapGeometry(bounds: geometry.bounds, projection: direction, mode: mode, plane: geometry.plane)
                view.update(next, region: next.region) { _ in }
                XCTAssertNil(view.displayedFrame)
                await view.waitUntilIdle()
                XCTAssertEqual(view.displayedFrame?.renderID, next.renderID)
                let sameKind = frame(width: 19, height: 21, projection: direction)
                if mode == .slice {
                    view.update(sameKind, region: sameKind.region) { _ in }
                    XCTAssertEqual(view.displayedFrame?.renderID, next.renderID)
                    await view.waitUntilIdle()
                    XCTAssertEqual(view.displayedFrame?.renderID, sameKind.renderID)
                }
            }
        }
    }

    @MainActor func testPipelineFailureIsReportedWithoutPublishingAnImage() async {
        var errors: [String] = []
        let view = MapMetalView(reportIssue: { errors.append($0) }) { _ in
            throw WorldError.invalid("Fixture pipeline failure")
        }
        let frame = frame(width: 16, height: 16)
        var published = false
        view.update(frame, region: frame.region) { _ in published = true }
        await view.waitUntilIdle()
        XCTAssertFalse(published)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors.first?.contains("Fixture pipeline failure") == true)
    }

    @MainActor func testGraphicsPreparationLeavesTheMainActorFreeAndPublishesTheLatestFrame() async {
        let gate = DispatchSemaphore(value: 0)
        let entered = expectation(description: "Graphics preparation started")
        let onMain = Mutex(false)
        let view = MapMetalView(preparePipeline: { device in
            onMain.withLock { $0 = Thread.isMainThread }
            entered.fulfill()
            gate.wait()
            return try MapMetalRenderer.preparePipeline(device: device)
        })
        defer { gate.signal() }
        let first = frame(width: 32, height: 16)
        let latest = frame(width: 19, height: 21)
        var published: [UUID] = []
        view.update(first, region: first.region) { published.append($0.renderID) }
        await fulfillment(of: [entered], timeout: 5)
        XCTAssertFalse(onMain.withLock { $0 })
        XCTAssertTrue(published.isEmpty)
        view.update(latest, region: latest.region) { published.append($0.renderID) }
        gate.signal()
        await view.waitUntilIdle()
        XCTAssertEqual(published, [latest.renderID])
    }

    @MainActor func testViewCanRetryTheSameFrameAfterPreparationFails() async {
        var errors: [String] = []
        let view = MapMetalView(reportIssue: { errors.append($0) })
        let valid = frame(width: 16, height: 16)
        var malformed = valid
        malformed.pixels = Data()
        var published: [UUID] = []
        view.update(malformed, region: malformed.region) { published.append($0.renderID) }
        await view.waitUntilIdle()
        XCTAssertTrue(published.isEmpty)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors.first?.contains("Map image dimensions do not match its data") == true)
        view.update(valid, region: valid.region) { published.append($0.renderID) }
        await view.waitUntilIdle()
        XCTAssertEqual(published, [valid.renderID])
        XCTAssertEqual(errors.count, 1)
    }

    @MainActor func testCameraOverlayUpdatesDoNotRedrawAnUnchangedMapBackground() async {
        let view = RecordingMapMetalView()
        let original = frame(width: 32, height: 16)
        view.frame = CGRect(x: 0, y: 0, width: 128, height: 128)
        view.update(original, region: original.region) { _ in }
        await view.waitUntilIdle()
        view.invalidations = 0
        for _ in 0..<240 { view.update(original, region: original.region) { _ in } }
        XCTAssertEqual(view.invalidations, 0)
        let zoomed = original.region.zoomed(by: 2, at: SIMD2(0.5, 0.5))
        view.update(original, region: zoomed) { _ in }
        XCTAssertEqual(view.invalidations, 1)
        view.invalidations = 0
        let changed = frame(width: 32, height: 16)
        var published: UUID?
        view.update(changed, region: zoomed) { published = $0.renderID }
        view.update(original, region: zoomed) { published = $0.renderID }
        await view.waitUntilIdle()
        XCTAssertNil(published)
        XCTAssertEqual(view.invalidations, 0)
        view.update(changed, region: zoomed) { published = $0.renderID }
        XCTAssertEqual(view.displayedFrame?.renderID, original.renderID)
        XCTAssertEqual(view.invalidations, 0)
        await view.waitUntilIdle()
        XCTAssertEqual(view.invalidations, 1)
        XCTAssertEqual(view.displayedFrame?.renderID, changed.renderID)
        XCTAssertEqual(published, changed.renderID)
    }

    func testFailedPreparationLeavesAtlasAndRevisionAvailableForRetry() throws {
        for reset in [false, true] {
            var state = MapTextureState(tileLimit: reset ? 1 : 2)
            let first = frame(width: 16, height: 16)
            _ = try state.update(first)
            var invalid = first
            invalid.renderID = UUID()
            invalid.textures = MapTextureGrid(indices: Array(repeating: 2, count: 256), tiles: [tile(180)])
            XCTAssertThrowsError(try state.update(invalid))
            XCTAssertEqual(state.renderID, first.renderID)
            invalid.textures = MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [tile(180)])
            let retried = try state.update(invalid)
            XCTAssertEqual(retried.previousID, first.renderID)
            XCTAssertEqual(retried.atlas.count, 1)
            XCTAssertEqual(retried.atlas[0].pixels, Data(tile(180).pixels))
            XCTAssertEqual(retried.replaceAtlas, reset)
        }
    }

    func testCancellationDoesNotReserveUnuploadedAtlasSlots() throws {
        var state = MapTextureState()
        let first = frame(width: 16, height: 16)
        _ = try state.update(first)
        var next = first
        next.renderID = UUID()
        next.textures = MapTextureGrid(indices: Array(repeating: 2, count: 256), tiles: [tile(180), tile(200)])
        let checks = Mutex(0)
        XCTAssertThrowsError(
            try state.update(next) {
                let cancelled = checks.withLock {
                    $0 += 1
                    return $0 == 3
                }
                if cancelled { throw CancellationError() }
            })
        XCTAssertEqual(state.renderID, first.renderID)
        XCTAssertEqual(try state.update(next).atlas.count, 2)
    }

    func testCancellationBeforeCommitPreservesThePreviousAtlas() throws {
        for reset in [false, true] {
            var state = MapTextureState(tileLimit: reset ? 1 : 2)
            let first = frame(width: 16, height: 16)
            _ = try state.update(first)
            var next = first
            next.renderID = UUID()
            next.textures = MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [tile(180)])
            var probe = state
            let checks = Mutex(0)
            let expected = try probe.update(next) { checks.withLock { $0 += 1 } }
            let total = checks.withLock { $0 }
            checks.withLock { $0 = 0 }
            XCTAssertThrowsError(
                try state.update(next) {
                    if checks.withLock({
                        $0 += 1
                        return $0 == total
                    }) {
                        throw CancellationError()
                    }
                })
            XCTAssertEqual(state.renderID, first.renderID)
            let retry = try state.update(next)
            XCTAssertEqual(retry.previousID, first.renderID)
            XCTAssertEqual(retry.replaceAtlas, expected.replaceAtlas)
            XCTAssertEqual(retry.atlas.map(\.pixels), expected.atlas.map(\.pixels))
        }
    }

    func testInvalidGPUPatchesPreserveDisplayedPixelsAndAllowRetry() throws {
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let first = frame(width: 16, height: 16)
        let before = try renderer.snapshot(frame: first, region: first.region, width: 32, height: 32)
        var next = first
        next.renderID = UUID()
        next.pixels[0] = 180
        next.textures = MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [tile(180)])
        var state = renderer.textureState
        let update = try state.update(next)
        let invalid = [
            MapImagePatch(rect: MapPixelRect(x: 0, y: 0, width: 16, height: 16), pixels: Data([255])),
            MapImagePatch(rect: MapPixelRect(x: Int.min, y: 0, width: 1, height: 1), pixels: Data(count: 4)),
            MapImagePatch(rect: MapPixelRect(x: 0, y: 0, width: Int.max, height: 1), pixels: Data()),
            MapImagePatch(rect: MapPixelRect(x: 16, y: 0, width: 1, height: 1), pixels: Data(count: 4)),
        ]
        for patch in invalid {
            let malformed = MapTextureUpdate(
                previousID: update.previousID, renderID: update.renderID,
                imageSize: update.imageSize, gridSize: update.gridSize, atlasRows: update.atlasRows,
                replaceColors: update.replaceColors, replaceIndices: update.replaceIndices, replaceAtlas: update.replaceAtlas,
                colors: [patch], indices: update.indices, atlas: update.atlas)
            XCTAssertThrowsError(try renderer.prepare(malformed, state: state))
            XCTAssertEqual(renderer.textureState.renderID, first.renderID)
            XCTAssertEqual(try renderer.snapshot(frame: first, region: first.region, width: 32, height: 32).pixels, before.pixels)
        }
        try renderer.prepare(update, state: state)
        let actual = try renderer.snapshot(frame: next, region: next.region, width: 32, height: 32)
        let fresh = try MapMetalRenderer(device: renderer.device).snapshot(frame: next, region: next.region, width: 32, height: 32)
        XCTAssertEqual(actual.pixels, fresh.pixels)
        XCTAssertNotEqual(actual.pixels, before.pixels)
    }

    func testInvalidImageSizesAndRasterTileBoundsThrowBeforeBufferAccess() throws {
        var state = MapTextureState()
        for (width, scale) in [(Int.max, 2), (Int.max, 1), (1, Int.max), (0, 1), (1, 0)] {
            let invalid = MapFrame(origin: .init(x: 0, z: 0), width: width, pixels: Data(), loaded: 0, total: 0, pixelScale: scale)
            XCTAssertThrowsError(try state.update(invalid))
        }
        for count in [255, 257] {
            var invalid = frame(width: 16, height: 16)
            invalid.known = Data(repeating: 255, count: count)
            XCTAssertThrowsError(try state.update(invalid))
            XCTAssertNil(state.renderID)
        }
        let huge = MapFrame(origin: .init(x: 0, z: 0), width: Int.max, pixels: Data(), loaded: 0, total: 0, known: Data([0]))
        XCTAssertTrue(huge.coverage.isEmpty)
        XCTAssertThrowsError(try state.update(huge))
        for (size, bytes, tile, offset) in [
            (SIMD2(Int.max, 2), 4, 16, SIMD2<Int>.zero),
            (SIMD2(1, 1), 4, 0, SIMD2<Int>.zero),
            (SIMD2(1, 1), 4, 16, SIMD2(Int.min, 0)),
        ] {
            let pixels = size == SIMD2(1, 1) ? Data(repeating: 0, count: bytes) : Data()
            XCTAssertThrowsError(
                try MapRasterChanges.patches(pixels, previous: pixels, size: size, bytesPerPixel: bytes, tileSize: tile, tileOffset: offset, check: {}))
        }
    }

    func testCoverageOnlyChangesReachTheGPUWithoutAnotherTextureOrColorUpload() throws {
        var first = frame(width: 32, height: 16)
        first.known = Data(repeating: 255, count: 512)
        let geometry = try XCTUnwrap(first.geometry)
        let product = try MapRasterAssembly.build(
            [
                (
                    geometry,
                    MapRasterProduct(
                        raster: ProjectedMap(pixels: first.pixels, depths: Array(repeating: 0, count: 512), known: first.known), textures: first.textures)
                )
            ],
            geometry: geometry, check: {})
        first.rasterLayout = product.layout
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let original = try renderer.snapshot(frame: first, region: first.region, width: 64, height: 32)
        for known in [UInt8(0), 255, 0] {
            var next = first
            next.renderID = UUID()
            next.known?[0] = known
            XCTAssertNil(next.rasterLayout)
            let actual = try renderer.snapshot(frame: next, region: next.region, width: 64, height: 32)
            let fresh = try MapMetalRenderer(device: renderer.device).snapshot(frame: next, region: next.region, width: 64, height: 32)
            XCTAssertEqual(actual.pixels, fresh.pixels)
            XCTAssertEqual(renderer.lastUploadBytes, 512)
            XCTAssertEqual(renderer.textureAllocations, 3)
            for y in 0..<32 {
                for x in 0..<64 where x >= 2 || y >= 2 {
                    let i = (x + y * 64) * 4
                    XCTAssertEqual(Array(actual.pixels[i..<i + 4]), Array(original.pixels[i..<i + 4]))
                }
            }
        }
    }

    func testOneChangedChunkUploadsOnlyItsColorsAndIndices() throws {
        var state = MapTextureState()
        let first = frame(width: 32, height: 32)
        _ = try state.update(first)
        var edited = first
        edited.renderID = UUID()
        edited.pixels[0] = 180
        edited.textures = MapTextureGrid(indices: [2] + Array(repeating: 1, count: 1023), tiles: [tile(80), tile(180)])
        let update = try state.update(edited)
        XCTAssertFalse(update.replaceColors)
        XCTAssertFalse(update.replaceIndices)
        XCTAssertFalse(update.replaceAtlas)
        XCTAssertEqual(update.colors.map(\.rect), [MapPixelRect(x: 0, y: 0, width: 16, height: 16)])
        XCTAssertEqual(update.indices.map(\.rect), [MapPixelRect(x: 0, y: 0, width: 16, height: 16)])
        XCTAssertEqual(update.atlas.count, 1)
        XCTAssertEqual(update.byteCount, 2560)
    }

    func testReorderedMaterialsAndMarkerChangesNeedNoUpload() throws {
        var state = MapTextureState()
        var first = frame(width: 32, height: 16)
        first.textures = MapTextureGrid(indices: (0..<512).map { UInt16($0 % 2 + 1) }, tiles: [tile(80), tile(180)])
        _ = try state.update(first)
        var reordered = first
        reordered.renderID = UUID()
        reordered.entities = [MapEntity(name: "Pig", position: .init(x: 0, y: 0, z: 0))]
        reordered.textures = MapTextureGrid(indices: (0..<512).map { UInt16(2 - $0 % 2) }, tiles: [tile(180), tile(80)])
        let update = try state.update(reordered)
        XCTAssertEqual(update.byteCount, 0)
        XCTAssertFalse(update.replaceAtlas)
    }

    func testPartialEdgeAndScaledPixelsKeepTheirExactExtent() throws {
        var state = MapTextureState()
        var first = frame(width: 19, height: 21)
        first.pixelScale = 2
        first.pixels = Data(repeating: 255, count: 38 * 42 * 4)
        _ = try state.update(first)
        var edited = first
        edited.renderID = UUID()
        edited.pixels[edited.pixels.count - 4] = 12
        let update = try state.update(edited)
        XCTAssertEqual(update.colors.map(\.rect), [MapPixelRect(x: 32, y: 10, width: 6, height: 32)])
        XCTAssertEqual(update.colors[0].pixels.count, 768)
    }

    func testTileUpdatesFollowWorldChunksWhenTheMapStartsInsideAChunk() throws {
        var state = MapTextureState()
        var first = frame(width: 32, height: 32)
        first.geometry = MapGeometry(
            bounds: BlockSelection(.init(x: -8, y: 0, z: 0), .init(x: 23, y: 31, z: 0)),
            projection: .north, mode: .slice, plane: 0)
        _ = try state.update(first)
        var edited = first
        edited.renderID = UUID()
        edited.pixels[8 * 4] = 180
        let update = try state.update(edited)
        XCTAssertEqual(update.colors.map(\.rect), [MapPixelRect(x: 8, y: 0, width: 16, height: 16)])
    }

    func testAtlasCapacityResetsBeforeReusingSlots() throws {
        var state = MapTextureState(tileLimit: 2)
        var value = frame(width: 16, height: 16)
        _ = try state.update(value)
        value.renderID = UUID()
        value.textures = MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [tile(120)])
        _ = try state.update(value)
        value.renderID = UUID()
        value.textures = MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [tile(180)])
        let update = try state.update(value)
        XCTAssertTrue(update.replaceAtlas)
        XCTAssertEqual(update.atlas.count, 1)
        XCTAssertEqual(update.atlas[0].pixels, Data(tile(180).pixels))
    }

    func testGPUPatchesPreserveNeighborsAndClearRemovedCoverage() throws {
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let first = frame(width: 32, height: 32)
        let before = try renderer.snapshot(frame: first, region: first.region, width: 64, height: 64)
        let allocations = renderer.textureAllocations
        var edited = first
        edited.renderID = UUID()
        edited.pixels[0] = 180
        edited.textures = MapTextureGrid(indices: [2] + Array(repeating: 1, count: 1023), tiles: [tile(80), tile(180)])
        let after = try renderer.snapshot(frame: edited, region: edited.region, width: 64, height: 64)
        XCTAssertEqual(renderer.textureAllocations, allocations)
        XCTAssertEqual(renderer.lastUploadBytes, 2560)
        XCTAssertGreaterThan(after.pixels[0], before.pixels[0])
        for y in 0..<64 {
            for x in 0..<64 where x >= 2 || y >= 2 {
                let i = (x + y * 64) * 4
                XCTAssertEqual(Array(after.pixels[i..<i + 4]), Array(before.pixels[i..<i + 4]))
            }
        }
        var cleared = edited
        cleared.renderID = UUID()
        cleared.pixels.replaceSubrange(0..<4, with: [0, 0, 0, 0])
        cleared.textures = MapTextureGrid(indices: [0] + Array(repeating: 1, count: 1023), tiles: [tile(80)])
        let empty = try renderer.snapshot(frame: cleared, region: cleared.region, width: 64, height: 64)
        XCTAssertEqual(Array(empty.pixels[0..<4]), [255, 255, 255, 255])
        for y in 0..<64 {
            for x in 0..<64 where x >= 2 || y >= 2 {
                let i = (x + y * 64) * 4
                XCTAssertEqual(Array(empty.pixels[i..<i + 4]), Array(before.pixels[i..<i + 4]))
            }
        }
        XCTAssertEqual(renderer.textureAllocations, allocations)
    }

    func testQueuedGPUUpdatesMatchFreshUploadAfterAtlasGrowthAndResize() throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MapMetalRenderer(device: device)
        for i in 0..<140 {
            var value = frame(width: i < 139 ? 32 : 19, height: i < 139 ? 16 : 21)
            value.textures = MapTextureGrid(indices: Array(repeating: 1, count: value.width * value.height), tiles: [tile(UInt8(i))])
            try renderer.prepare(value)
            if i == 139 {
                let actual = try renderer.snapshot(frame: value, region: value.region, width: 76, height: 84)
                let fresh = try MapMetalRenderer(device: device).snapshot(frame: value, region: value.region, width: 76, height: 84)
                XCTAssertEqual(actual.pixels, fresh.pixels)
            }
        }
        XCTAssertEqual(renderer.textureAllocations, 6)
    }

    func testStaleUploadCannotReplaceANewerGPUFrame() throws {
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        let first = frame(width: 16, height: 16)
        try renderer.prepare(first)
        var stale = renderer.textureState
        let next = frame(width: 16, height: 16)
        let update = try stale.update(next)
        try renderer.prepare(frame(width: 16, height: 16))
        XCTAssertThrowsError(try renderer.prepare(update, state: stale))
        XCTAssertEqual(renderer.uploads, 1)
    }

    @MainActor func testOnlyTheLatestPreparedFramePublishesItsMarkersAndPickingData() async {
        let view = MapMetalView()
        let first = frame(width: 32, height: 16)
        var latest = frame(width: 19, height: 21)
        latest.entities = [MapEntity(name: "Pig", position: .init(x: -16, y: 0, z: 0))]
        latest.depths = Array(repeating: 0, count: latest.width * latest.height)
        latest.known = Data(repeating: 255, count: latest.width * latest.height)
        var published: [MapFrame] = []
        view.update(first, region: first.region) { published.append($0) }
        view.update(latest, region: latest.region) { published.append($0) }
        await view.waitUntilIdle()
        XCTAssertEqual(published.map(\.renderID), [latest.renderID])
        XCTAssertEqual(published.first?.entities.map(\.name), ["Pig"])
        XCTAssertEqual(published.first?.exactPosition(x: 0, z: 0), latest.exactPosition(x: 0, z: 0))
    }

    @MainActor func testLargeMapUpdatesMeasureAssemblyFrameUploadAndMemory() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let geometry = MapGeometry(bounds: BlockSelection(.zero, .init(x: 1023, y: 15, z: 1023)), projection: .top, mode: .surface, plane: 0)
        let products = [UInt8(80), 180].map { red in
            let image = tile(red)
            return MapRasterProduct(
                raster: ProjectedMap(
                    pixels: Data(image.pixels), depths: Array(repeating: 0, count: 256), known: Data(repeating: 255, count: 256),
                    terrainHeights: Array(repeating: 15, count: 256)),
                textures: MapTextureGrid(indices: Array(repeating: 1, count: 256), tiles: [image]))
        }
        let initial = (0..<4096).map { index in
            let lower = BlockPosition(x: index % 64 * 16, y: 0, z: index / 64 * 16)
            return (MapGeometry(bounds: BlockSelection(lower, lower + SIMD3(15, 15, 15)), projection: .top, mode: .surface, plane: 0), products[0])
        }
        func preparedFrame(_ product: MapRasterProduct) -> MapFrame {
            var frame = MapFrame(
                origin: .init(x: 0, z: 0), width: geometry.width, pixels: product.raster.pixels, loaded: 4096, total: 4096, geometry: geometry,
                depths: product.raster.depths, terrainHeights: product.raster.terrainHeights, occupiedHeight: product.raster.occupiedHeight(in: geometry),
                textures: product.textures, known: product.raster.known,
                coverage: MapCoverage.rectangles(product.raster.known, width: geometry.width, height: geometry.height))
            frame.rasterLayout = product.layout
            return frame
        }
        var samples: [[String: Any]] = []
        for side in [1, 16, 64] {
            let dirty = side * side
            var parts = initial
            var seed = try MapRasterAssembly.build(parts, geometry: geometry, check: {})
            let renderer = try MapMetalRenderer(device: device)
            try renderer.prepare(preparedFrame(seed))
            var state = renderer.textureState
            for iteration in 0..<8 {
                try autoreleasepool {
                    let memoryBefore = try XCTUnwrap(ProcessMemory.read()).fields
                    let began = ProcessInfo.processInfo.systemUptime
                    let cpuBegan = ScenarioBenchmark.cpuTime()
                    var changed = parts
                    for z in 0..<side {
                        for x in 0..<side { changed[x + z * 64].1 = products[(iteration + 1) % 2] }
                    }
                    let inputEnd = ProcessInfo.processInfo.systemUptime
                    let cpuInput = ScenarioBenchmark.cpuTime()
                    let product = try MapRasterAssembly.build(changed, geometry: geometry, previous: seed, check: {})
                    let assemblyEnd = ProcessInfo.processInfo.systemUptime
                    let cpuAssembly = ScenarioBenchmark.cpuTime()
                    let memoryAssembly = try XCTUnwrap(ProcessMemory.read()).fields
                    let frameBegan = ProcessInfo.processInfo.systemUptime
                    let cpuFrameBegan = ScenarioBenchmark.cpuTime()
                    let frame = preparedFrame(product)
                    let frameEnd = ProcessInfo.processInfo.systemUptime
                    let cpuFrame = ScenarioBenchmark.cpuTime()
                    let update = try state.update(frame)
                    let preparationEnd = ProcessInfo.processInfo.systemUptime
                    let cpuPreparation = ScenarioBenchmark.cpuTime()
                    try renderer.prepare(update, state: state)
                    let actual = try renderer.snapshot(frame: frame, region: frame.region, width: 640, height: 640)
                    let gpuEnd = ProcessInfo.processInfo.systemUptime
                    let cpuGPU = ScenarioBenchmark.cpuTime()
                    let uploaded = renderer.lastUploadBytes
                    let memoryGPU = try XCTUnwrap(ProcessMemory.read()).fields
                    let fullBegan = ProcessInfo.processInfo.systemUptime
                    let cpuFullBegan = ScenarioBenchmark.cpuTime()
                    let full = try MapRasterAssembly.build(changed, geometry: geometry, check: {})
                    let fullEnd = ProcessInfo.processInfo.systemUptime
                    let cpuFullEnd = ScenarioBenchmark.cpuTime()
                    let expectedFrame = preparedFrame(full)
                    let fullRenderer = try MapMetalRenderer(device: device)
                    let fullGPUStart = ProcessInfo.processInfo.systemUptime
                    let expected = try fullRenderer.snapshot(frame: expectedFrame, region: expectedFrame.region, width: 640, height: 640)
                    let fullGPUEnd = ProcessInfo.processInfo.systemUptime
                    XCTAssertEqual(actual.pixels, expected.pixels)
                    XCTAssertEqual(product.raster.pixels, full.raster.pixels)
                    XCTAssertEqual(product.raster.depths, full.raster.depths)
                    XCTAssertEqual(product.raster.known, full.raster.known)
                    XCTAssertEqual(product.raster.terrainHeights, full.raster.terrainHeights)
                    samples.append([
                        "changed_tiles": dirty, "iteration": iteration,
                        "input_ms": (inputEnd - began) * 1000, "input_cpu_ms": cpuInput - cpuBegan,
                        "assembly_ms": (assemblyEnd - inputEnd) * 1000, "assembly_cpu_ms": cpuAssembly - cpuInput,
                        "frame_ms": (frameEnd - frameBegan) * 1000, "frame_cpu_ms": cpuFrame - cpuFrameBegan,
                        "upload_preparation_ms": (preparationEnd - frameEnd) * 1000, "upload_preparation_cpu_ms": cpuPreparation - cpuFrame,
                        "upload_draw_readback_ms": (gpuEnd - preparationEnd) * 1000, "upload_draw_readback_cpu_ms": cpuGPU - cpuPreparation,
                        "ready_tiles_to_readback_ms": (gpuEnd - began) * 1000,
                        "uploaded_bytes": uploaded, "color_patches": update.colors.count, "index_patches": update.indices.count,
                        "texture_allocations": renderer.textureAllocations,
                        "memory_before": memoryBefore, "memory_after_assembly": memoryAssembly, "memory_after_readback": memoryGPU,
                        "fresh_full_assembly_ms": (fullEnd - fullBegan) * 1000, "fresh_full_assembly_cpu_ms": cpuFullEnd - cpuFullBegan,
                        "fresh_full_upload_draw_readback_ms": (fullGPUEnd - fullGPUStart) * 1000,
                    ])
                    parts = changed
                    seed = product
                }
            }
        }
        let report: [String: Any] = [
            "scope": "1024x1024 Surface from 4096 ready 16x16 tiles; 8 color-only updates for each dirty fraction; one process, offscreen 640x640 readback",
            "limitations": [
                "No source I/O, Minecraft ray tracing, physical present, energy or process-isolated A/B comparison",
                "Memory values are stage snapshots; peak_rss_bytes is the process lifetime high-water mark, not the operation peak",
                "Fresh full GPU reference allocates resources and is a correctness reference, not a like-for-like upload latency baseline",
            ],
            "samples": samples,
        ]
        let directory = URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_PERFORMANCE_OUTPUT"] ?? "/tmp/structura-map-large-updates")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: directory.appendingPathComponent("map-large-updates.json"))
    }

    func testR32ChunkUpdatePreparationAndGPUReadbackMeasurement() throws {
        try ScenarioBenchmark.requireReleaseProfile()
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        var reports: [[String: Any]] = []
        for projection in [OrthographicProjection.top, .north, .east] {
            let first = frame(width: 1024, height: projection == .top ? 1024 : 384, projection: projection)
            let renderer = try MapMetalRenderer(device: device)
            try renderer.prepare(first)
            var state = renderer.textureState
            var preparation: [Double] = []
            var presentation: [Double] = []
            var fullUploads: [Double] = []
            var bytes: [Int] = []
            for i in 0..<48 {
                var edited = first
                edited.renderID = UUID()
                let index = i % 2 == 0 ? 2 : 1
                var indices = first.textures!.indices
                for y in 0..<16 {
                    for x in 0..<16 {
                        indices[x + y * 1024] = UInt16(index)
                        edited.pixels[(x + y * 1024) * 4] = index == 2 ? 180 : 80
                    }
                }
                edited.textures = MapTextureGrid(indices: indices, tiles: [tile(80), tile(180)])
                let start = ProcessInfo.processInfo.systemUptime
                let update = try state.update(edited)
                preparation.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
                let draw = ProcessInfo.processInfo.systemUptime
                try renderer.prepare(update, state: state)
                let height = projection == .top ? 640 : 240
                _ = try renderer.snapshot(frame: edited, region: edited.region, width: 640, height: height)
                presentation.append((ProcessInfo.processInfo.systemUptime - draw) * 1000)
                bytes.append(renderer.lastUploadBytes)
                let fresh = try MapMetalRenderer(device: device)
                let full = ProcessInfo.processInfo.systemUptime
                _ = try fresh.snapshot(frame: edited, region: edited.region, width: 640, height: height)
                fullUploads.append((ProcessInfo.processInfo.systemUptime - full) * 1000)
            }
            XCTAssertEqual(renderer.textureAllocations, 3)
            XCTAssertEqual(Set(bytes.dropFirst()), [1536])
            reports.append([
                "projection": projection.rawValue, "size": [first.width, first.height], "preparation_ms": preparation,
                "upload_and_gpu_readback_ms": presentation, "uploaded_bytes": bytes, "texture_allocations": renderer.textureAllocations,
                "full_prepare_upload_and_readback_ms": fullUploads, "full_upload_bytes": first.pixels.count + first.width * first.height * 2 + 2048,
            ])
        }
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        try JSONSerialization.data(withJSONObject: reports, options: [.prettyPrinted, .sortedKeys])
            .write(to: URL(fileURLWithPath: "/tmp/structura-map-tile-updates-\(configuration).json"))
    }

    private func frame(width: Int, height: Int, projection: OrthographicProjection = .north) -> MapFrame {
        let low = SIMD3(-16, 0, -16)
        var high = low
        high[projection.horizontalAxis] += width - 1
        high[projection.verticalAxis] += height - 1
        let geometry = MapGeometry(
            bounds: BlockSelection(.init(x: low.x, y: low.y, z: low.z), .init(x: high.x, y: high.y, z: high.z)),
            projection: projection, mode: .slice, plane: low[projection.depthAxis])
        return MapFrame(
            origin: geometry.bounds.lower.column, width: width,
            pixels: Data(Array(repeating: [UInt8(80), 120, 150, 255], count: width * height).flatMap { $0 }), loaded: 1, total: 1,
            geometry: geometry, textures: MapTextureGrid(indices: Array(repeating: 1, count: width * height), tiles: [tile(80)]))
    }

    private func tile(_ red: UInt8) -> RasterImage {
        RasterImage(width: 16, height: 16, pixels: Array(repeating: [red, 120, 150, 255], count: 256).flatMap { $0 })
    }
}

@MainActor private final class RecordingMapMetalView: MapMetalView {
    var invalidations = 0
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidations += 1
        super.setNeedsDisplay(invalidRect)
    }
}
