import Analysis
import Assets
import Combine
import Document
import Formats
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapLocalTests: XCTestCase {
    func testZoomPanAndOpeningMUseAllPreparedLocalMapsWithoutRebuildingOrReading() async throws {
        let fixture = try LocalMapFixture()
        defer { fixture.remove() }
        try await fixture.prepare()
        try await fixture.verifyZoom()
        await fixture.maps.retire().value
    }

    func testMarkerGroupingStaysAnchoredToTheWorldWhilePanning() {
        let entities = (0..<30).map { MapEntity(name: "Creature", position: .init(x: $0 * 2, y: 0, z: 0)) }
        let a = MapViewRegion(center: SIMD3(25, 0, 0), span: 192, projection: .top)
        let b = MapViewRegion(center: SIMD3(26, 0, 1), span: 192, projection: .top)
        let first = MapMarkerLayout.visible(entities, region: a, size: CGSize(width: 320, height: 320), icons: true)
        let moved = MapMarkerLayout.visible(entities, region: b, size: CGSize(width: 320, height: 320), icons: true)
        XCTAssertEqual(first.map(\.entity.position), moved.map(\.entity.position))
    }

    func testOverlappingMarkersDoNotAlternateAtZoomBucketBoundaries() {
        let entities = [10, 11].map { MapEntity(name: "Axolotl", position: .init(x: $0, y: 0, z: 10)) }
        let size = CGSize(width: 320, height: 320)
        var winners: [BlockPosition] = []
        for step in 0..<240 {
            let span = 120 - Double(step) * 0.25
            let region = MapViewRegion(center: SIMD3(10, 0, 10), span: span, projection: .top)
            let markers = MapMarkerLayout.visible(entities, region: region, size: size, icons: true)
            XCTAssertEqual(markers.count, 1, "One-block separation is less than the 24-point icon width throughout this zoom")
            if let marker = markers.first { winners.append(marker.entity.position) }
        }
        XCTAssertEqual(Set(winners), [entities[0].position])
    }

    func testDenseMarkerLayoutMeasurement() throws {
        guard let output = ProcessInfo.processInfo.environment["STRUCTURA_MARKER_MEASUREMENTS"] else { throw XCTSkip("Explicit zoom layout measurement") }
        let entities = (0..<20000).map { MapEntity(name: "Creature", position: .init(x: $0 % 200, y: 0, z: $0 / 200)) }
        let size = CGSize(width: 640, height: 640)
        var times: [Double] = []
        var counts: [Int] = []
        for index in 0..<65 {
            let region = MapViewRegion(center: SIMD3(100, 0, 50), span: 240 - Double(index) * 0.5, projection: .top)
            let started = ProcessInfo.processInfo.systemUptime
            let markers = MapMarkerLayout.visible(entities, region: region, size: size, icons: true)
            if index >= 5 {
                times.append((ProcessInfo.processInfo.systemUptime - started) * 1000)
                counts.append(markers.count)
            }
        }
        try JSONSerialization.data(
            withJSONObject: ["entities": entities.count, "layout_ms": times, "visible_counts": counts], options: [.prettyPrinted, .sortedKeys]
        )
        .write(to: URL(fileURLWithPath: output))
    }

    func testCompleteTerrainAndCreatureMarkersArePublishedTogether() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let entity: NBT = .compound(["id": .string("minecraft:pig"), "Pos": .list(type: 6, [.double(8), .double(16), .double(8)])])
        let data = try NBTWriter.encode(.compound(["DataVersion": .int(3955), "Position": .ints([0, 0]), "Entities": .list(type: 10, [entity])]))
        try AnvilWriter.write([ColumnAddress(x: 0, z: 0): data], to: world.appendingPathComponent("entities"))
        let store = WorldStore(world: world)
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:]), localPresentation: true) { frames.append($0) }
        _ = try await store.read(.init(x: 0, z: 0))
        let geometry = LocalMapGeometry.surface(at: SIMD3(8, 16, 8), height: .overworld)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1)
        await map.waitUntilIdle()
        let complete = frames.filter(\.isComplete)
        XCTAssertFalse(complete.isEmpty)
        XCTAssertTrue(complete.allSatisfy { $0.hasEntityMarkers && $0.entities.count == 1 })
        await map.finish()
    }

    func testLocalMapResumesImmediatelyAfterCancellingARequest() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        _ = try await store.read(.init(x: 0, z: 0))
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: MaterialLibrary(textures: [], layers: [:]), localPresentation: true) { frames.append($0) }
        let geometry = LocalMapGeometry.plane(at: SIMD3(8, 90, 8), height: .overworld, projection: .north)
        await map.update(geometry: geometry, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.invalidate(revision: 2)
        await map.update(geometry: geometry, view: DocumentView(), revision: 3, includeMarkers: false)
        await map.waitUntilIdle()
        XCTAssertEqual(frames.last?.revision, 3)
        XCTAssertTrue(frames.last?.isComplete == true)
        await map.finish()
    }

    func testDistantHighTerrainDoesNotPushTheVisibleSliceBelowTheWindow() {
        let geometry = LocalMapGeometry.plane(at: SIMD3(8, 175, 8), height: .overworld, projection: .north)
        var depths = [Int32](repeating: -1, count: geometry.width * geometry.height)
        for x in 0..<geometry.width {
            let top = abs(x - 512) < 100 ? 70 : 250
            for y in 0..<geometry.height where geometry.position(x: x, y: y, depth: 0).y <= top { depths[x + y * geometry.width] = 0 }
        }
        let map = ProjectedMap(pixels: Data(), depths: depths)
        let profile = MapHeightProfile(map, geometry: geometry)
        let position = SIMD3<Double>(8, 175, 8)
        let occupied = profile.height(
            around: position, span: 192,
            region: MapFrame(origin: geometry.bounds.lower.column, width: geometry.width, pixels: Data(), loaded: 1, total: 1, geometry: geometry).region)
        XCTAssertEqual(occupied?.maximum, 71)
        let region = MapPlaneSession.region(at: position, height: .overworld, projection: .north, occupiedHeight: occupied, span: 192, aspect: 0.625)
        XCTAssertGreaterThan(region.coordinates(SIMD3(8, 70, 8)).y, 0)
        XCTAssertLessThan(region.coordinates(SIMD3(8, 70, 8)).y, 1)
        XCTAssertEqual(region.height / region.span, 0.625)
    }
}

@MainActor private final class LocalMapFixture {
    let root: URL
    let world: URL
    let temporary: Bool
    let store: WorldStore
    let document: WorldDocument
    let materials: MaterialLibrary
    let maps = MapSession()
    let position: SIMD3<Double>
    private var readyColumns = Set<ColumnAddress>()

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = ProcessInfo.processInfo.environment["STRUCTURA_LOCAL_MAP_WORLD"]
        temporary = path == nil
        world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        let store = WorldStore(world: world)
        self.store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
        let texture = TexturePixels(name: "stone", rgba: Array(repeating: [UInt8(90), 120, 150, 255], count: 256).flatMap { $0 })
        materials = try temporary ? MaterialLibrary(textures: [texture], layers: ["stone": 0]) : TestResources.materials()
        position = temporary ? SIMD3(8, 90, 8) : SIMD3(-944.6, 156.5, 444.9)
    }

    func prepare() async throws {
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        maps.update(position: position, sideVisible: false)
        let center = ColumnAddress(x: Int(floor(position.x / 16)), z: Int(floor(position.z / 16)))
        let radius = temporary ? 0 : 32
        for z in -radius...radius {
            for x in -radius...radius where x * x + z * z <= radius * radius {
                let address = center.offset(x, z)
                do {
                    if try await store.read(address) != nil { readyColumns.insert(address) }
                } catch WorldError.notGenerated {}
            }
        }
        let started = ProcessInfo.processInfo.systemUptime
        let volumeBefore = await store.cartographyStatistics().decodes
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()
        if !temporary {
            let milliseconds = (ProcessInfo.processInfo.systemUptime - started) * 1000
            try "Local Surface + two projections after source reads: \(milliseconds) ms; generated columns \(readyColumns.count)"
                .write(toFile: "/tmp/structura-local-preparation.txt", atomically: true, encoding: .utf8)
            let volumeAfter = await store.cartographyStatistics().decodes
            let stats = await store.cartographyVolumeStatistics()
            XCTAssertEqual(volumeAfter, volumeBefore)
            XCTAssertGreaterThanOrEqual(stats.entries, readyColumns.count)
            try JSONSerialization.data(
                withJSONObject: [
                    "entries": stats.entries, "bytes": stats.bytes, "hits": stats.hits,
                    "additional_anvil_decodes": volumeAfter - volumeBefore, "prepared_views_ms": milliseconds,
                ], options: [.prettyPrinted, .sortedKeys]
            )
            .write(to: URL(fileURLWithPath: "/tmp/structura-local-packed-volume.json"))
        }
    }

    func verifyZoom() async throws {
        let frame = try XCTUnwrap(maps.frame)
        let planes = try maps.crossSections.map { try XCTUnwrap($0.frame) }
        XCTAssertEqual(frame.width, 1024)
        XCTAssertEqual(planes.map(\.width), [1024, 1024])
        if !temporary {
            let bytes = ([frame] + planes).map {
                $0.pixels.count + ($0.depths?.count ?? 0) * 4 + ($0.known?.count ?? 0) + $0.coverage.count * 32 + ($0.textures?.byteCount ?? 0)
            }
            try "Prepared frame bytes Surface/North/East: \(bytes)".write(toFile: "/tmp/structura-local-frame-bytes.txt", atomically: true, encoding: .utf8)
        }
        let reads = await store.statistics().reads
        let decodes = await store.cartographyStatistics().decodes
        maps.shown = true
        maps.focus(.east)
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.mode, .projection)
        XCTAssertEqual(maps.projection, .east)
        XCTAssertEqual(maps.frame?.renderID, planes[1].renderID)
        maps.chooseMode(.surface)
        await maps.waitUntilIdle()
        let ready = try XCTUnwrap(maps.frame)
        let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
        try renderer.prepare(ready)
        var samples: [Double] = []
        for i in 0..<48 {
            let start = ProcessInfo.processInfo.systemUptime
            maps.zoom(i % 2 == 0 ? 1.2 : 1 / 1.2)
            maps.pan(CGSize(width: i % 2 == 0 ? 4 : -4, height: 1), size: CGSize(width: 640, height: 640))
            maps.zoomCrossSection(
                .north, factor: i % 2 == 0 ? 1.2 : 1 / 1.2,
                region: maps.miniRegion(at: position, projection: .north, size: CGSize(width: 320, height: 200), frame: planes[0]))
            _ = try renderer.snapshot(frame: ready, region: maps.region(.top), width: 640, height: 640)
            samples.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
        }
        await maps.waitUntilIdle()
        XCTAssertEqual(maps.frame?.renderID, frame.renderID)
        XCTAssertEqual(maps.crossSections.map { $0.frame?.revision }, planes.map(\.revision))
        XCTAssertEqual(renderer.uploads, 1)
        let finalReads = await store.statistics().reads
        let finalDecodes = await store.cartographyStatistics().decodes
        XCTAssertEqual(finalReads, reads)
        XCTAssertEqual(finalDecodes, decodes)
        let sorted = samples.sorted()
        let report =
            "LOCAL_MAP 48 zoom/pan + GPU readback at 640²: p50 \(sorted[24]) ms, p95 \(sorted[45]) ms; rebuilds 0, uploads 1, new reads 0, new volume decodes 0"
        print(report)
        if !temporary {
            try report.write(toFile: "/tmp/structura-local-map-performance.txt", atomically: true, encoding: .utf8)
            let geometry = try XCTUnwrap(frame.geometry)
            let known = try XCTUnwrap(frame.known)
            for address in readyColumns {
                let point = BlockPosition(x: address.x * 16 + 8, y: 0, z: address.z * 16 + 8)
                guard point.x >= geometry.bounds.lower.x, point.x <= geometry.bounds.upper.x,
                    point.z >= geometry.bounds.lower.z, point.z <= geometry.bounds.upper.z
                else { continue }
                let coordinate = geometry.coordinate(point)
                XCTAssertEqual(known[coordinate.x + coordinate.y * geometry.width], 255, "Missing ready Surface chunk \(address)")
            }
            let surface = try renderer.snapshot(frame: ready, region: maps.region(.top), width: 640, height: 640)
            try ExportImages.png(surface.pixels, width: surface.width, height: surface.height)
                .write(to: URL(fileURLWithPath: "/tmp/structura-local-Surface.png"))
            for plane in maps.crossSections {
                let value = try XCTUnwrap(plane.frame)
                XCTAssertTrue(value.depths?.contains(where: { $0 >= 0 }) == true)
                let region = maps.miniRegion(at: position, projection: plane.projection, size: CGSize(width: 640, height: 400), frame: value)
                let renderer = try MapMetalRenderer(device: XCTUnwrap(MTLCreateSystemDefaultDevice()))
                let image = try renderer.snapshot(frame: value, region: region, width: 640, height: 400)
                try ExportImages.png(image.pixels, width: image.width, height: image.height)
                    .write(to: URL(fileURLWithPath: "/tmp/structura-local-\(plane.projection.rawValue).png"))
            }
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
        if temporary { try? FileManager.default.removeItem(at: world) }
    }
}
