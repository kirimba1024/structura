import XCTest
import simd
@testable import Structura

@MainActor final class PreviewReuseTests: XCTestCase {
    func testDefaultsAndModeSwitchesReuseBothReadyViews() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let projections = ProjectionSession(document: document)
        XCTAssertEqual(projections.mode,.sides)
        XCTAssertEqual(projections.coloring,.families)
        XCTAssertEqual(projections.layers,.ground)
        projections.shown = true
        projections.materials = MaterialLibrary(textures: [],layers: [:])
        let bounds = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 3,y: 3,z: 3))
        projections.update(.init(selection: bounds,shape: .box,cells: nil))
        await projections.waitUntilIdle()
        let image = try XCTUnwrap(projections.images.first)
        XCTAssertNil(projections.sheet?.cavernRadius)
        XCTAssertEqual(projections.sheet?.views.first?.geometry.bounds,bounds)
        projections.mode = .model
        await projections.waitUntilIdle()
        let modelRevision = projections.modelRevision
        projections.mode = .sides
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.images.first === image)
        projections.mode = .model
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.modelRevision,modelRevision)
        projections.mode = .sides
        projections.mode = .sides
        XCTAssertFalse(projections.running)
        let changed = try await document.fill(bounds,with: BlockState.air,id: UUID())
        projections.documentChanged(changed.view)
        XCTAssertTrue(projections.running)
        await projections.waitUntilIdle()
        XCTAssertTrue(projections.sheet!.views.allSatisfy { $0.depths.allSatisfy { $0 == -1 } })
        projections.cancel()
    }

    func testOrbitWheelZoomChangesDistanceAndRejectsInvalidInput() {
        var orbit = ModelOrbit()
        let first = orbit.eye(center: .zero,radius: 10,aspect: 1)
        orbit.zoom(40)
        let closer = orbit.eye(center: .zero,radius: 10,aspect: 1)
        XCTAssertLessThan(simd_length(closer),simd_length(first))
        orbit.zoom(-40)
        XCTAssertEqual(simd_length(orbit.eye(center: .zero,radius: 10,aspect: 1)),simd_length(first),accuracy: 0.001)
        let before = orbit
        orbit.zoom(.nan); orbit.zoom(.infinity)
        XCTAssertEqual(orbit,before)
        for _ in 0..<100 { orbit.zoom(1000) }
        XCTAssertEqual(orbit.scale,16)
        for _ in 0..<100 { orbit.zoom(-1000) }
        XCTAssertEqual(orbit.scale,0.25)
    }

    func testOtherFloorsAndLayerSwitchesReuseTheSelection() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world,draft: DocumentDraft(world: world,directory: world.appendingPathComponent("draft"))) { try await store.documentSource($0) }
        try await document.restore()
        let projections = ProjectionSession(document: document)
        projections.shown = true
        projections.materials = MaterialLibrary(textures: [],layers: [:])
        let bounds = BlockSelection(BlockPosition(x: 1,y: 1,z: 1),BlockPosition(x: 3,y: 3,z: 3))
        let started = ProcessInfo.processInfo.systemUptime
        projections.update(.init(selection: bounds))
        await projections.waitUntilIdle()
        let image = try XCTUnwrap(projections.images.first)
        print("PREVIEW_FIRST_READY \((ProcessInfo.processInfo.systemUptime-started)*1000) ms")
        projections.mode = .model
        await projections.waitUntilIdle()
        let modelRevision = projections.modelRevision
        let otherFloor = BlockPosition(x: 1,y: 20,z: 1)
        let outside = try await document.fill(BlockSelection(otherFloor,otherFloor),with: BlockState(name: "minecraft:stone",properties: [:]),id: UUID())
        projections.documentChanged(outside.view)
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.modelRevision,modelRevision)
        projections.mode = .sides
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.images.first === image)
        projections.layers = []
        await projections.waitUntilIdle()
        projections.layers = .ground
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.images.first === image)
        for _ in 0..<100 {
            projections.mode = .model
            XCTAssertFalse(projections.running)
            projections.mode = .sides
            XCTAssertFalse(projections.running)
        }
        let inside = try await document.fill(bounds,with: BlockState.air,id: UUID())
        projections.documentChanged(inside.view)
        XCTAssertTrue(projections.running)
        await projections.waitUntilIdle()
        XCTAssertTrue(projections.sheet!.views.allSatisfy { $0.depths.allSatisfy { $0 == -1 } })
        projections.cancel()
    }
}
