import AppKit
import Assets
import Combine
import Document
import Formats
import Maps
import MapsCore
import Meshing
import PixelUI
import Streaming
import TestSupport
import WorldFiles
import WorldModel
import XCTest

@MainActor final class ReportedMapGapTests: XCTestCase {
    func testPasteAndSaveKeepBothStationarySlicesReadyBeforeTerrainReloads() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata = NBT.compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let store = WorldStore(world: world)
        let backing = DocumentPersistence.world(world)
        let document = WorldDocument(world: world, persistence: backing, sourcesChanged: { await store.refresh($0, affected: $1) }) {
            try await store.documentSource($0)
        }
        let materials = MaterialLibrary(textures: [], layers: [:])
        let maps = MapSession()
        let position = SIMD3<Double>(8.5, 20.5, 8.5)
        let target = BlockPosition(x: 8, y: 20, z: 8)
        let empty = target + SIMD3(0, 1, 0)
        await maps.connect(store: store, materials: materials, height: .init(minimum: 0, height: 32), document: document, bounds: nil)
        for plane in maps.crossSections { plane.projects = false }
        _ = try await store.read(target.column)
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()

        let gold = BlockState(name: "minecraft:gold_block", properties: [:])
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [gold], indices: [0], objects: [])
        let paste = PlacementPlan(clipboard: clipboard, origin: target)
        let edit = try await document.edit(paste.edits(), label: "Paste", id: UUID())
        await maps.documentChanged(edit)
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()
        let before = try maps.crossSections.map { try XCTUnwrap($0.frame) }
        let saved = try await document.save()
        let stillCached = await store.cachedColumns([target.column])
        XCTAssertNil(stillCached[target.column])
        let disk = try XCTUnwrap(try AnvilReader(world: world).read(target.column))
        XCTAssertEqual(disk.sections[target.section]?.state(target.x, target.y & 15, target.z), gold)
        let beforeReads = await store.statistics().reads

        var published: [MapFrame] = []
        let observations = maps.crossSections.map { plane in
            plane.$content.dropFirst().sink { content in
                if let frame = content?.frame { published.append(frame) }
            }
        }
        defer { for observation in observations { observation.cancel() } }
        await maps.documentChanged(saved)
        XCTAssertEqual(maps.crossSections.map { $0.frame?.renderID }, before.map { Optional($0.renderID) })
        maps.update(position: position, sideVisible: true, force: true)
        await maps.waitUntilIdle()

        for (plane, previous) in zip(maps.crossSections, before) {
            let after = try XCTUnwrap(plane.frame)
            let geometry = try XCTUnwrap(after.geometry)
            let candidates = published.filter { $0.geometry?.projection == plane.projection }
            XCTAssertFalse(candidates.isEmpty)
            for frame in candidates {
                XCTAssertEqual(frame.documentRevision, saved.revision)
                XCTAssertEqual(frame.pixels, previous.pixels)
                XCTAssertEqual(frame.depths, previous.depths)
                XCTAssertEqual(frame.known, previous.known)
                XCTAssertEqual(frame.coverage, previous.coverage)
            }
            let point = geometry.coordinate(target)
            let index = point.x + point.y * geometry.width
            XCTAssertEqual(after.depths?[index], 0)
            XCTAssertEqual(after.known?[index], 255)
            let x = (Double(point.x) + 0.5) / Double(geometry.width)
            let y = (Double(point.y) + 0.5) / Double(geometry.height)
            XCTAssertEqual(maps.exactPosition(in: after, x: x, z: y), target)
            let air = geometry.coordinate(empty)
            XCTAssertEqual(after.known?[air.x + air.y * geometry.width], 255)
            XCTAssertEqual(after.depths?[air.x + air.y * geometry.width], -1)
            let unknown = geometry.coordinate(target + (plane.projection == .north ? SIMD3(16, 0, 0) : SIMD3(0, 0, 16)))
            XCTAssertEqual(after.known?[unknown.x + unknown.y * geometry.width], 0)
            let unknownX = (Double(unknown.x) + 0.5) / Double(geometry.width)
            XCTAssertNil(maps.exactPosition(in: after, x: unknownX, z: y))
        }
        let reads = await store.statistics().reads
        XCTAssertEqual(reads - beforeReads, 1)
        await maps.stop()
    }

    func testMountainAtNegativeXMatchesFreshProjectionAfterSliceAndCacheReuse() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["STRUCTURA_MAP_GAP_WORLD"], let output = environment["STRUCTURA_MAP_GAP_OUTPUT"] else {
            throw XCTSkip("Explicit read-only reproduction of the reported mountain gap")
        }
        let directory = URL(fileURLWithPath: output)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = WorldStore(world: URL(fileURLWithPath: path))
        await store.setCartographyCenter(.init(x: -8, z: 75))
        let materials = MaterialLibrary(textures: [], layers: [:])
        let overview = MapOverview(store: store, materials: materials)
        await store.configureCartography(materials: materials, history: overview, view: DocumentView())
        let position = SIMD3<Double>(-120.5, 168, 1215.5)
        let geometry = LocalMapGeometry.plane(at: position, height: .overworld, projection: .east, projects: true)
        let columns = geometry.columns
        var loaded = 0
        try await withThrowingTaskGroup(of: Bool.self) { group in
            var next = 0
            func schedule(_ address: ColumnAddress) { group.addTask { try await store.read(address) != nil } }
            while next < min(4, columns.count) {
                schedule(columns[next])
                next += 1
            }
            for try await present in group {
                if present { loaded += 1 }
                if next < columns.count {
                    schedule(columns[next])
                    next += 1
                }
            }
        }
        var frames: [MapFrame] = []
        let map = WorldMap(store: store, materials: materials, localPresentation: true) { frames.append($0) }
        let slice = LocalMapGeometry.plane(at: position, height: .overworld, projection: .east, projects: false)
        await map.update(geometry: slice, view: DocumentView(), revision: 1, includeMarkers: false)
        await map.waitUntilIdle()
        await map.update(geometry: geometry, view: DocumentView(), revision: 2, includeMarkers: false)
        await map.waitUntilIdle()
        let projected = try XCTUnwrap(frames.last)
        XCTAssertEqual(projected.geometry?.mode, .projection)
        let prepared = try await store.cartographyColumns(columns)
        let fresh = try MapProjectionRaster.build(geometry, columns: prepared, materials: materials)
        XCTAssertEqual(projected.known, fresh.known)
        XCTAssertEqual(projected.depths, fresh.depths)
        XCTAssertEqual(projected.pixels, fresh.pixels)
        let image = try XCTUnwrap(PixelImage.rgba(projected.pixels, width: projected.width, height: projected.height))
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
            .write(to: directory.appendingPathComponent("east-projection.png"))
        let heights = (1180..<1250).map { z -> [String: Int] in
            let pixel = geometry.coordinate(.init(x: -121, y: 80, z: z))
            return [
                "z": z, "depth": Int(projected.depths?[pixel.x + pixel.y * geometry.width] ?? -2),
                "known": Int(projected.known?[pixel.x + pixel.y * geometry.width] ?? 0),
            ]
        }
        try JSONSerialization.data(
            withJSONObject: ["loaded": loaded, "requested": columns.count, "prepared": prepared.count, "heights": heights],
            options: [.prettyPrinted, .sortedKeys]
        )
        .write(to: directory.appendingPathComponent("projection.json"))
        await map.finish()
        await overview.stop()
    }
}
