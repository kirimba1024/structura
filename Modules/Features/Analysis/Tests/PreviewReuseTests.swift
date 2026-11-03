import Analysis
import Assets
import Document
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import WorldModel

@MainActor final class PreviewReuseTests: XCTestCase {
    func testCachedBlockRetriesWithANewRenderRevisionAfterReopening() async throws {
        let projections = try recoveryPreview()
        projections.showVirtual(recoveryBlock())
        await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model)
        let revision = projections.modelRevision
        XCTAssertFalse(model.opaque.isEmpty)
        projections.modelFailed(WorldError.invalid("First GPU failure"), revision: revision)
        let failure = try XCTUnwrap(projections.failure)
        await projections.waitUntilIdle()
        XCTAssertEqual(projections.modelRevision, revision)
        XCTAssertEqual(projections.failure, failure)
        projections.modelFailed(WorldError.invalid("Repeated GPU failure"), revision: revision)
        XCTAssertEqual(projections.failure, failure)
        projections.shown = false
        projections.shown = true
        await projections.waitUntilIdle()
        let recovered = try XCTUnwrap(projections.model)
        XCTAssertGreaterThan(projections.modelRevision, revision)
        XCTAssertNil(projections.failure)
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.status.contains("faces"))
        XCTAssertEqual(recovered.opaque.withUnsafeBufferPointer { $0.baseAddress }, model.opaque.withUnsafeBufferPointer { $0.baseAddress })
        let status = projections.status
        projections.modelFailed(WorldError.invalid("Retired GPU failure"), revision: revision)
        XCTAssertNil(projections.failure)
        XCTAssertEqual(projections.status, status)
    }

    func testOldGPUFailureCannotPoisonACompatibleSelectionRefresh() async throws {
        let projections = try recoveryPreview()
        let value = recoveryBlock()
        projections.showVirtual(value)
        await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model)
        let revision = projections.modelRevision
        projections.showVirtual(value, at: .init(x: 12, y: 20, z: 30))
        XCTAssertTrue(projections.running)
        projections.modelFailed(WorldError.invalid("Old frame failed while refreshing"), revision: revision)
        XCTAssertNil(projections.failure)
        await projections.waitUntilIdle()
        let recovered = try XCTUnwrap(projections.model)
        XCTAssertNil(projections.failure)
        XCTAssertFalse(projections.running)
        XCTAssertGreaterThan(projections.modelRevision, revision)
        XCTAssertTrue(projections.status.contains("faces"))
        XCTAssertEqual(recovered.opaque.withUnsafeBufferPointer { $0.baseAddress }, model.opaque.withUnsafeBufferPointer { $0.baseAddress })
    }

    func testCachedEntityRestoresItsSummaryAndRenderRevisionAfterFailure() async throws {
        let projections = try recoveryPreview()
        let entity = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:zombie"), "UUID": .ints([1, 2, 3, 4]),
                            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                        ])
                    ])
            ).first)
        projections.showEntity(entity)
        await projections.waitUntilIdle()
        let model = try XCTUnwrap(projections.model)
        let revision = projections.modelRevision
        XCTAssertFalse(model.opaque.isEmpty)
        projections.modelFailed(WorldError.invalid("Entity GPU failure"), revision: revision)
        XCTAssertNotNil(projections.failure)
        projections.shown = false
        projections.shown = true
        await projections.waitUntilIdle()
        let recovered = try XCTUnwrap(projections.model)
        XCTAssertGreaterThan(projections.modelRevision, revision)
        XCTAssertNil(projections.failure)
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.status.contains("faces"))
        XCTAssertEqual(recovered.opaque.withUnsafeBufferPointer { $0.baseAddress }, model.opaque.withUnsafeBufferPointer { $0.baseAddress })
    }

    private func recoveryPreview() throws -> ProjectionSession {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/selection-gpu-recovery")) { _ in nil }
        let projections = ProjectionSession(document: document)
        projections.materials = try TestResources.materials()
        return projections
    }

    private func recoveryBlock() -> BlockClipboard {
        BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [.init(name: "minecraft:stone", properties: [:])], indices: [0], objects: [])
    }

    func testDefaultsAndModeSwitchesReuseBothReadyViews() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let projections = ProjectionSession(document: document)
        XCTAssertEqual(projections.mode, .model)
        XCTAssertEqual(projections.coloring, .families)
        XCTAssertEqual(projections.layers, .ground)
        projections.mode = .sides
        projections.shown = true
        projections.materials = MaterialLibrary(textures: [], layers: [:])
        let bounds = BlockSelection(BlockPosition(x: 1, y: 1, z: 1), BlockPosition(x: 3, y: 3, z: 3))
        projections.update(.init(selection: bounds, shape: .box, cells: nil))
        await projections.waitUntilIdle()
        let image = try XCTUnwrap(projections.images.first)
        XCTAssertNil(projections.sheet?.cavernRadius)
        XCTAssertEqual(projections.sheet?.views.first?.geometry.bounds, bounds)
        projections.mode = .model
        await projections.waitUntilIdle()
        let modelRevision = projections.modelRevision
        projections.mode = .sides
        XCTAssertFalse(projections.running)
        XCTAssertTrue(projections.images.first === image)
        projections.mode = .model
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.modelRevision, modelRevision)
        projections.mode = .sides
        projections.mode = .sides
        XCTAssertFalse(projections.running)
        let changed = try await document.fill(bounds, with: BlockState.air, id: UUID())
        projections.documentChanged(changed.view)
        XCTAssertTrue(projections.running)
        await projections.waitUntilIdle()
        XCTAssertTrue(try XCTUnwrap(projections.sheet).views.allSatisfy { $0.depths.allSatisfy { $0 == -1 } })
        projections.cancel()
    }

    func testOrbitWheelZoomChangesDistanceAndRejectsInvalidInput() {
        var orbit = ModelOrbit()
        let first = orbit.eye(center: .zero, radius: 10, aspect: 1, projectionTangent: 0.7)
        orbit.zoom(40)
        let closer = orbit.eye(center: .zero, radius: 10, aspect: 1, projectionTangent: 0.7)
        XCTAssertLessThan(simd_length(closer), simd_length(first))
        orbit.zoom(-40)
        XCTAssertEqual(simd_length(orbit.eye(center: .zero, radius: 10, aspect: 1, projectionTangent: 0.7)), simd_length(first), accuracy: 0.001)
        let before = orbit
        orbit.zoom(.nan)
        orbit.zoom(.infinity)
        XCTAssertEqual(orbit, before)
        for _ in 0..<100 { orbit.zoom(1000) }
        XCTAssertEqual(orbit.scale, 16)
        for _ in 0..<100 { orbit.zoom(-1000) }
        XCTAssertEqual(orbit.scale, 0.25)
    }

    func testOrbitFitsDifferentProjectionsWithoutChangingTheViewDirection() {
        let orbit = ModelOrbit()
        let center = SIMD3<Float>(2, 3, 4)
        let narrow = orbit.eye(center: center, radius: 10, aspect: 1, projectionTangent: 0.5) - center
        let wide = orbit.eye(center: center, radius: 10, aspect: 1, projectionTangent: 1) - center
        XCTAssertEqual(simd_length(narrow), simd_length(wide) * 2, accuracy: 0.001)
        XCTAssertEqual(simd_normalize(narrow).x, simd_normalize(wide).x, accuracy: 0.001)
        XCTAssertEqual(simd_normalize(narrow).y, simd_normalize(wide).y, accuracy: 0.001)
        XCTAssertEqual(simd_normalize(narrow).z, simd_normalize(wide).z, accuracy: 0.001)
    }

    func testModelOrbitKeepsAStableDistanceAndFitsEveryAutomaticRotation() {
        for size: SIMD3<Float> in [.init(0.4, 0.5, 0.01), .init(0.3, 1.7, 0.3), .init(8, 2, 5)] {
            for aspect: Float in [0.5, 1, 2.5] {
                var largestSpan: Float = 0
                let distance = simd_length(ModelOrbit().eye(center: .zero, halfExtent: size, aspect: aspect, projectionTangent: 0.7))
                for angle in stride(from: 0.0, to: 360, by: 15) {
                    let orbit = ModelOrbit(azimuth: angle)
                    let tangent: Float = 0.7
                    let eye = orbit.eye(center: .zero, halfExtent: size, aspect: aspect, projectionTangent: tangent)
                    XCTAssertEqual(simd_length(eye), distance, accuracy: 0.0001)
                    let forward = simd_normalize(-eye)
                    let right = simd_normalize(simd_cross(forward, SIMD3<Float>(0, 1, 0)))
                    let up = simd_cross(right, forward)
                    var span: Float = 0
                    for x in [-size.x, size.x] {
                        for y in [-size.y, size.y] {
                            for z in [-size.z, size.z] {
                                let offset = SIMD3(x, y, z) - eye
                                let depth = simd_dot(offset, forward)
                                XCTAssertGreaterThan(depth, 0)
                                let point = SIMD2(simd_dot(offset, right) / (depth * tangent * aspect), simd_dot(offset, up) / (depth * tangent))
                                span = max(span, abs(point.x), abs(point.y))
                            }
                        }
                    }
                    XCTAssertLessThanOrEqual(span, 0.94)
                    largestSpan = max(largestSpan, span)
                }
                XCTAssertGreaterThan(largestSpan, 0.8)
                for elevation in [-60.0, 0, 80] {
                    let orbit = ModelOrbit(elevation: elevation)
                    XCTAssertEqual(simd_length(orbit.eye(center: .zero, halfExtent: size, aspect: aspect, projectionTangent: 0.7)), distance, accuracy: 0.0001)
                }
            }
        }
    }

    func testOtherFloorsAndLayerSwitchesReuseTheSelection() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let projections = ProjectionSession(document: document)
        projections.mode = .sides
        projections.shown = true
        projections.materials = MaterialLibrary(textures: [], layers: [:])
        let bounds = BlockSelection(BlockPosition(x: 1, y: 1, z: 1), BlockPosition(x: 3, y: 3, z: 3))
        let started = ProcessInfo.processInfo.systemUptime
        projections.update(.init(selection: bounds))
        await projections.waitUntilIdle()
        let image = try XCTUnwrap(projections.images.first)
        print("PREVIEW_FIRST_READY \((ProcessInfo.processInfo.systemUptime-started)*1000) ms")
        projections.mode = .model
        await projections.waitUntilIdle()
        let modelRevision = projections.modelRevision
        let otherFloor = BlockPosition(x: 1, y: 20, z: 1)
        let outside = try await document.fill(BlockSelection(otherFloor, otherFloor), with: BlockState(name: "minecraft:stone", properties: [:]), id: UUID())
        projections.documentChanged(outside.view)
        XCTAssertFalse(projections.running)
        XCTAssertEqual(projections.modelRevision, modelRevision)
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
        let inside = try await document.fill(bounds, with: BlockState.air, id: UUID())
        projections.documentChanged(inside.view)
        XCTAssertTrue(projections.running)
        await projections.waitUntilIdle()
        XCTAssertTrue(try XCTUnwrap(projections.sheet).views.allSatisfy { $0.depths.allSatisfy { $0 == -1 } })
        projections.cancel()
    }
}
