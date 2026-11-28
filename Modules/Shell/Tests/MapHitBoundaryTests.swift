import AppKit
import Assets
import Document
import Editing
import Maps
import MapsCore
import Meshing
import Streaming
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapHitBoundaryTests: XCTestCase {
    func testOnlyVisibleKnownTerrainAcceptsCoordinatesAtEveryPixelScale() {
        for scale in [1, 4] {
            var frame = self.frame(scale: scale)
            XCTAssertTrue(frame.containsTerrain(x: 0.125, z: 0.125))
            for unit in [SIMD2<Double>(-0.01, 0.5), SIMD2(1, 0.5), SIMD2(0.5, -0.01), SIMD2(0.5, 1), SIMD2(.nan, 0.5)] {
                XCTAssertFalse(frame.containsTerrain(x: unit.x, z: unit.y))
            }
            frame.known?[0] = 0
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
            frame.known?[0] = 255
            frame.depths?[0] = -1
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
            frame.depths?[0] = 0
            for y in 0..<scale { for x in 0..<scale { frame.pixels[(x + y * frame.imageWidth) * 4 + 3] = 0 } }
            XCTAssertFalse(frame.containsTerrain(x: 0.125, z: 0.125))
        }
    }

    func testCanvasIgnoresUnknownEmptyOutsideAndOverlayPointsWithoutMovingCameraOrSelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 1, y: 1, z: 1), extending: false)
        await editing.waitForSelection()
        session.openMap(.top)
        session.maps.creatures = .off
        let camera = AsyncTestCheckpoint(session.camera.position)
        let selection = AsyncTestCheckpoint(editing.selectionModel.snapshot)
        let marker = session.maps.marker
        let frame = AsyncTestCheckpoint(self.frame(documentRevision: await editing.document.revision))
        let size = CGSize(width: 160, height: 160)
        let point = CGPoint(x: 20, y: 20)
        for mode in 0..<4 {
            for teleport in [false, true] {
                clickCanvas(mode: mode, teleport: teleport, point: point, size: size, frame: frame.value, session: session)
                await session.maps.waitForPicking()
                XCTAssertEqual(session.camera.position, camera.value)
                XCTAssertEqual(editing.selectionModel.snapshot, selection.value)
                XCTAssertEqual(session.maps.marker, marker)
                XCTAssertTrue(session.maps.shown)
            }
        }
        for unit in [CGPoint(x: 1, y: 1), CGPoint(x: 159, y: 159)] {
            clickUnknown(unit, size: size, frame: frame.value, session: session)
        }
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, camera.value)
        XCTAssertTrue(session.maps.shown)
        session.mapClick(point, size: size, teleport: true, frame: frame.value)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(0.5, 17, 0.5))
        XCTAssertFalse(session.maps.shown)
        XCTAssertEqual(editing.selectionModel.snapshot, selection.value)
        await session.shutdown()
    }

    func testEmptyDoubleClickSupersedesAnEarlierPendingTerrainRead() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let document = editing.document
        let began = expectation(description: "Surface column read began")
        let gate = BrushPathReadGate(began)
        let delayed = WorldDocument(world: fixture.root) { address in
            await gate.wait()
            return try await document.source(address)
        }
        await session.maps.connect(
            store: WorldStore(world: fixture.root), materials: MaterialLibrary(textures: [], layers: [:]),
            height: WorldHeight(minimum: 0, height: 8), document: delayed, bounds: nil)
        session.openMap(.top)
        await session.maps.waitUntilIdle()
        session.maps.creatures = .off
        let camera = session.camera.position
        let selection = editing.selectionModel.snapshot
        let size = CGSize(width: 160, height: 160)
        let point = CGPoint(x: 20, y: 20)
        var frame = self.frame(documentRevision: await delayed.revision)
        frame.isApproximate = true
        let canvas = MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
        canvas.click(point, size: size, region: frame.region, teleport: true)
        await fulfillment(of: [began], timeout: 3)
        let waiting = expectation(description: "Waiting for the first Surface point")
        let pending = Task {
            waiting.fulfill()
            await session.maps.waitForPicking()
        }
        await fulfillment(of: [waiting], timeout: 3)
        clickCanvas(mode: 1, teleport: true, point: point, size: size, frame: frame, session: session)
        await gate.release()
        await pending.value
        XCTAssertEqual(session.camera.position, camera)
        XCTAssertEqual(editing.selectionModel.snapshot, selection)
        XCTAssertTrue(session.maps.shown)

        canvas.click(point, size: size, region: frame.region, teleport: true)
        await session.maps.waitForPicking()
        XCTAssertEqual(session.camera.position, SIMD3(0.5, 2, 0.5))
        await session.shutdown()
    }

    func testMapInputDoesNotDispatchClicksOverOverlayControlsOrBeyondItsVisibleBounds() throws {
        let input = MapScrollInput.Control(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        input.exclusions = [CGRect(x: 160, y: 0, width: 40, height: 40)]
        var clicks = 0
        input.click = { _, _, _, _ in clicks += 1 }
        func click(_ point: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: .zero, modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 2, pressure: 0)
                )
                input.mouseEvent(event, at: point)
            }
        }
        try click(CGPoint(x: 180, y: 20))
        try click(CGPoint(x: -1, y: 20))
        try click(CGPoint(x: 200, y: 20))
        try click(CGPoint(x: 20, y: 100))
        XCTAssertEqual(clicks, 0)
        try click(CGPoint(x: 20, y: 20))
        XCTAssertEqual(clicks, 1)
    }

    private func clickCanvas(mode: Int, teleport: Bool, point: CGPoint, size: CGSize, frame: MapFrame, session: DocumentSession) {
        var sample = frame
        if mode == 0 { sample.known?[0] = 0 }
        if mode == 1 {
            sample.depths?[0] = -1
            sample.pixels[3] = 0
        }
        let region = mode == 2 ? MapViewRegion(center: SIMD3(80, 0, 80), span: 4, projection: .top) : frame.region
        let canvas = MapCanvas(session: session, frame: sample, image: nil, projection: .top, usesMetal: false)
        canvas.click(point, size: size, region: region, teleport: teleport, excluding: mode == 3 ? [CGRect(x: 0, y: 0, width: 40, height: 40)] : [])
    }

    private func clickUnknown(_ point: CGPoint, size: CGSize, frame: MapFrame, session: DocumentSession) {
        var empty = frame
        empty.known = Data(repeating: 0, count: 16)
        session.mapClick(point, size: size, teleport: true, frame: empty)
    }

    private func frame(scale: Int = 1, documentRevision: UInt64? = nil) -> MapFrame {
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 3, y: 15, z: 3)), projection: .top, mode: .surface, plane: 0)
        return MapFrame(
            origin: .init(x: 0, z: 0), width: 4, pixels: Data(Array(repeating: [UInt8(80), 120, 90, 255], count: 16 * scale * scale).flatMap { $0 }),
            loaded: 1, total: 1, geometry: geometry, depths: [Int32](repeating: 0, count: 16), pixelScale: scale, known: Data(repeating: 255, count: 16),
            documentRevision: documentRevision)
    }
}
