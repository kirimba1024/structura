import Assets
import Document
import MapsCore
import Meshing
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapSlicePresentationTests: XCTestCase {
    func testSliceStatusUsesFinishedCoverageForEmptyPartialAndUnknownPlanes() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        let maps = session.maps
        await maps.connect(
            store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil,
            reportIssue: { session.issues.report($0.description) })
        _ = try await store.read(.init(x: 0, z: 0))
        maps.mode = .slice
        maps.projection = .top
        maps.radius = -0.375
        maps.update(position: SIMD3(8, 30, 8), sideVisible: false)
        maps.shown = true
        maps.setPlane(30)
        await maps.waitUntilIdle()
        XCTAssertFalse(maps.isUpdating(.top))
        XCTAssertEqual(maps.frame?.coveredCellCount, 16)
        XCTAssertEqual(maps.status(.top), "Slice · Y 30 · No blocks on this plane")

        let address = ColumnAddress(x: 1, z: 0)
        let file = world.appendingPathComponent("region/r.0.0.mca")
        var bytes = try Data(contentsOf: file)
        bytes.replaceSubrange(4..<8, with: [0, 0, 3, 1])
        bytes.append(Data(repeating: 0, count: 4096))
        bytes.replaceSubrange(12_288..<12_294, with: [0, 0, 0, 2, 3, 127])
        try bytes.write(to: file)
        _ = try await store.source(address)
        maps.update(position: SIMD3(16, 30, 8), sideVisible: false)
        await maps.waitUntilIdle()
        XCTAssertFalse(maps.isUpdating(.top))
        XCTAssertEqual(maps.frame?.coveredCellCount, 8)
        XCTAssertEqual(maps.status(.top), "Slice · Y 30 · Part of this plane has no map data")
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Map chunk 1, 0") && $0.text.contains("NBT root must be a compound") })

        maps.update(position: SIMD3(40, 30, 8), sideVisible: false)
        await maps.waitUntilIdle()
        XCTAssertFalse(maps.isUpdating(.top))
        XCTAssertEqual(maps.frame?.coveredCellCount, 0)
        XCTAssertEqual(maps.status(.top), "Slice · Y 30 · No map data on this plane")
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("NBT root must be a compound") })
        await session.shutdown()
    }

    func testExpandedSliceAndProjectionDeliverAllSixDirectionsAfterSurface() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        await session.maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil)
        _ = try await store.read(.init(x: 0, z: 0))
        session.maps.update(position: SIMD3(8, 8, 8), sideVisible: false)
        session.maps.shown = true
        for mode in [MapMode.surface, .projection, .slice, .surface] {
            session.maps.chooseMode(mode)
            for direction in mode == .surface ? [.top] : OrthographicProjection.allCases {
                session.maps.selectProjection(direction)
                if mode != .surface { session.maps.setPlane(1) }
                await session.maps.waitUntilIdle()
                XCTAssertEqual(session.maps.mode, mode)
                XCTAssertEqual(session.maps.projection, direction)
                let frame = try XCTUnwrap(session.maps.contents[direction]?.frame)
                XCTAssertEqual(frame.geometry?.projection, direction)
                XCTAssertEqual(frame.geometry?.mode, mode)
                XCTAssertTrue(frame.depths?.contains { $0 >= 0 } == true)
                XCTAssertFalse(session.maps.isUpdating(direction))
            }
        }
        await session.maps.retire().value
    }

    func testSlicesKeepTheCameraViewportAndShowTerrainAfterNavigationWithoutNewReads() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_SLICE_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer {
            try? FileManager.default.removeItem(at: root)
            if path == nil { try? FileManager.default.removeItem(at: world) }
        }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) {
            try await store.documentSource($0)
        }
        let texture = TexturePixels(name: "stone", rgba: (0..<256).flatMap { _ in [UInt8(40), 160, 80, 255] })
        let materials =
            try path == nil
            ? MaterialLibrary(textures: [texture], layers: ["stone": 0])
            : TestResources.materials()
        let session = DocumentSession(options: try LaunchOptions([]))
        session.camera.position = path == nil ? SIMD3(8, 175.4, 8) : SIMD3(66.3, 175.4, 94.1)
        await session.maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        session.maps.update(position: session.camera.position, sideVisible: false)
        let center = ColumnAddress(x: Int(floor(session.camera.position.x / 16)), z: Int(floor(session.camera.position.z / 16)))
        for z in -7...7 { for x in -7...7 { _ = try await store.read(center.offset(x, z)) } }
        for plane in session.maps.crossSections { plane.projects = false }
        session.maps.update(position: session.camera.position, sideVisible: true, force: true)
        await session.maps.waitUntilIdle()
        let before = await store.statistics()
        let sidebarSize = CGSize(width: 320, height: 200)
        for plane in session.maps.crossSections {
            let frame = try XCTUnwrap(plane.frame)
            XCTAssertNotNil(frame.occupiedHeight)
            XCTAssertEqual(frame.geometry?.mode, .slice)
            let region = session.maps.miniRegion(at: session.camera.position, projection: plane.projection, size: sidebarSize, frame: frame)
            XCTAssertEqual(region, session.maps.miniRegion(at: session.camera.position, projection: plane.projection, size: sidebarSize))
            XCTAssertEqual(region.center.y, session.camera.position.y)
        }
        let terrain = try XCTUnwrap(session.maps.crossSections.first?.frame?.occupiedHeight)
        session.camera.position.y = Double(terrain.minimum) + Double(terrain.height) / 2
        session.maps.update(position: session.camera.position, sideVisible: true)
        for plane in session.maps.crossSections {
            let frame = try XCTUnwrap(plane.frame)
            let region = session.maps.miniRegion(at: session.camera.position, projection: plane.projection, size: sidebarSize, frame: frame)
            session.maps.zoomCrossSection(plane.projection, factor: 2, region: region)
            XCTAssertGreaterThan(
                try render(
                    session, projection: plane.projection, frame: frame, image: plane.image,
                    size: sidebarSize, name: "slice-sidebar-\(plane.projection.rawValue)"),
                500)
        }
        session.maps.shown = true
        session.maps.chooseMode(.slice)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.projection, .north)
        for direction in [OrthographicProjection.north, .south, .east, .west] {
            session.maps.selectProjection(direction)
            await session.maps.waitUntilIdle()
            let frame = try XCTUnwrap(session.maps.contents[direction]?.frame)
            XCTAssertEqual(frame.geometry?.mode, .slice)
            XCTAssertEqual(frame.geometry?.bounds.lower.y, -64)
            XCTAssertEqual(frame.geometry?.bounds.upper.y, 319)
            XCTAssertFalse(session.maps.isUpdating(direction))
            XCTAssertGreaterThan(
                try render(
                    session, projection: direction, frame: frame, image: session.maps.contents[direction]?.image,
                    size: CGSize(width: 640, height: 640), name: "slice-full-\(direction.rawValue)"), 500)
        }
        session.maps.selectProjection(.top)
        session.maps.setPlane(5)
        await session.maps.waitUntilIdle()
        XCTAssertTrue(session.maps.frame?.depths?.contains { $0 >= 0 } == true)
        session.maps.setPlane(2000)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.status(.top), "Slice · Y 2000 · No blocks on this plane")
        let after = await store.statistics()
        XCTAssertEqual(after.reads, before.reads)
        await session.maps.retire().value
    }

    private func render(_ session: DocumentSession, projection: OrthographicProjection, frame: MapFrame, image: CGImage?, size: CGSize, name: String) throws
        -> Int
    {
        let host = NSHostingView(
            rootView: MapCanvas(session: session, frame: frame, image: image, projection: projection, usesMetal: false)
                .frame(width: size.width, height: size.height))
        host.frame = CGRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
        var count = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 2) {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if max(color.redComponent, color.greenComponent, color.blueComponent) < 0.75 { count += 1 }
            }
        }
        return count
    }
}
