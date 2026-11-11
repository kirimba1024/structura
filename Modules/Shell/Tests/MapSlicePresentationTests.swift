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

    func testSlicesShowTerrainBelowTheCameraInSidebarAndFullMapWithoutNewReads() async throws {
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
        session.maps.update(position: session.camera.position, sideVisible: true, force: true)
        await session.maps.waitUntilIdle()
        let before = await store.statistics()
        for plane in session.maps.crossSections {
            let frame = try XCTUnwrap(plane.frame)
            XCTAssertNotNil(frame.occupiedHeight)
            let region = session.maps.miniRegion(at: session.camera.position, projection: plane.projection, size: CGSize(width: 320, height: 200), frame: frame)
            XCTAssertLessThan(region.center.y, session.camera.position.y)
            XCTAssertGreaterThan(
                try render(
                    session, projection: plane.projection, frame: frame, image: plane.image,
                    size: CGSize(width: 320, height: 200), name: "slice-sidebar-\(plane.projection.rawValue)"), 500)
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
        XCTAssertTrue(session.maps.status(.top)?.contains("No blocks on this plane") == true)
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
