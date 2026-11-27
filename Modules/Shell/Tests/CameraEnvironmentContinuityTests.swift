import AppKit
import Document
import Editing
import Foundation
import Meshing
import Observation
import Rendering
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class CameraEnvironmentContinuityTests: XCTestCase {
    func testUnrelatedEditRetainsWaterAndLavaUntilTheSameEyeRefreshes() async throws {
        for kind in ["water", "lava"] {
            for point in [BlockPosition(x: 8, y: 0, z: 8), .init(x: -1, y: 15, z: -1)] {
                let column = fluidColumn(kind, at: point)
                let document = world(column)
                let environment = CameraEnvironment()
                let eye = point.vector + SIMD3(repeating: 0.5)
                environment.connect(document)
                XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true), .zero)
                await environment.waitUntilIdle()
                let ready = environment.fog(for: camera(eye), revision: 0, enabled: true)
                XCTAssertGreaterThan(ready.w, 0)
                XCTAssertEqual(environment.biome(at: eye), "minecraft:swamp")
                let change = try await document.fill(
                    BlockSelection(.init(x: 40, y: 0, z: 8), .init(x: 40, y: 0, z: 8)),
                    with: .init(name: "minecraft:stone", properties: [:]), id: UUID())
                XCTAssertGreaterThan(change.revision, 0)
                XCTAssertEqual(environment.fog(for: camera(eye), revision: change.revision, enabled: true), ready)
                XCTAssertEqual(environment.fog(for: camera(eye), revision: change.revision, enabled: false), .zero)
                XCTAssertEqual(
                    environment.fog(for: camera(eye), revision: change.revision, enabled: true, water: kind != "water", lava: kind != "lava"), .zero)
                await environment.waitUntilIdle()
                XCTAssertEqual(environment.fog(for: camera(eye), revision: change.revision, enabled: true), ready)
                let outside = eye + SIMD3(64, 0, 0)
                XCTAssertEqual(environment.fog(for: camera(outside), revision: change.revision, enabled: true), .zero)
                await environment.waitUntilIdle()
                XCTAssertEqual(environment.fog(for: camera(outside), revision: change.revision, enabled: true), .zero)
                environment.connect(nil)
            }
        }
    }

    func testLocalFluidEditsAndUndoRedoRefreshTheCachedSampleAtTheSameEye() async throws {
        let point = BlockPosition(x: 8, y: 0, z: 8)
        let eye = point.vector + SIMD3(repeating: 0.5)
        let document = world(fluidColumn("water", at: point))
        let environment = CameraEnvironment()
        environment.connect(document)
        _ = environment.fog(for: camera(eye), revision: 0, enabled: true)
        await environment.waitUntilIdle()
        let water = environment.fog(for: camera(eye), revision: 0, enabled: true)
        XCTAssertGreaterThan(water.w, 0)
        let removal = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
        XCTAssertEqual(environment.fog(for: camera(eye), revision: removal.revision, enabled: true), water)
        await environment.waitUntilIdle()
        XCTAssertEqual(environment.fog(for: camera(eye), revision: removal.revision, enabled: true), .zero)
        let lava = BlockState(name: "minecraft:lava", properties: ["level": "0"])
        let replacement = try await document.fill(BlockSelection(point, point), with: lava, id: UUID())
        let changed = expectation(description: "Ready environment invalidates an idle observer")
        XCTAssertEqual(environment.fog(for: camera(eye), revision: replacement.revision, enabled: true), .zero)
        withObservationTracking {
            _ = environment.revision
        } onChange: {
            changed.fulfill()
        }
        await environment.waitUntilIdle()
        await fulfillment(of: [changed], timeout: 1)
        let readyLava = environment.fog(for: camera(eye), revision: replacement.revision, enabled: true)
        XCTAssertGreaterThan(readyLava.w, water.w)
        let undo = try await document.undo(id: UUID())
        XCTAssertEqual(environment.fog(for: camera(eye), revision: undo.revision, enabled: true), readyLava)
        await environment.waitUntilIdle()
        XCTAssertEqual(environment.fog(for: camera(eye), revision: undo.revision, enabled: true), .zero)
        let redo = try await document.redo(id: UUID())
        XCTAssertEqual(environment.fog(for: camera(eye), revision: redo.revision, enabled: true), .zero)
        await environment.waitUntilIdle()
        XCTAssertEqual(environment.fog(for: camera(eye), revision: redo.revision, enabled: true), readyLava)
        environment.connect(nil)
    }

    func testLateReadCannotRestoreThePreviousWorldOrDisconnectedFog() async throws {
        let point = BlockPosition(x: 8, y: 0, z: 8)
        let eye = point.vector + SIMD3(repeating: 0.5)
        for disconnect in [false, true] {
            let began = expectation(description: "Old water column read held")
            let gate = CameraEnvironmentReadGate(column: fluidColumn("water", at: point), began: began)
            let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/old-camera-environment")) { await gate.read($0) }
            let environment = CameraEnvironment()
            environment.connect(document)
            _ = environment.fog(for: camera(eye), revision: 0, enabled: true)
            await fulfillment(of: [began], timeout: 1)
            let waiting = expectation(description: "Waiter attached to old environment work")
            let old = Task { @MainActor in
                waiting.fulfill()
                await environment.waitUntilIdle()
            }
            await fulfillment(of: [waiting], timeout: 1)
            environment.connect(disconnect ? nil : world(fluidColumn("lava", at: point)))
            XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true), .zero)
            await environment.waitUntilIdle()
            let expected = environment.fog(for: camera(eye), revision: 0, enabled: true)
            if disconnect { XCTAssertEqual(expected, .zero) } else { XCTAssertGreaterThan(expected.w, 0.1) }
            let revision = environment.revision
            await gate.release()
            await old.value
            XCTAssertEqual(environment.revision, revision)
            XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true), expected)
            environment.connect(nil)
        }
    }

    func testReadyFogWakesOnDemandActivityAndReplacesTheCachedBackdrop() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let session = fixture.session
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        do {
            let editing = try XCTUnwrap(session.editing)
            if let coordinator = session.coordinator { await coordinator.finish(flushCache: false) }
            let point = BlockPosition(x: 0, y: 1, z: 0)
            XCTAssertTrue(
                editing.submit(
                    .edit(RegionEdit(selection: BlockSelection(point, point), state: .init(name: "minecraft:water", properties: ["level": "0"]))),
                    immediately: true))
            await editing.waitForAction()
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
            editing.select(entity)
            await editing.waitForSelection()
            session.startSelecting()
            session.openDataEditor(entities: true)
            await editing.waitForDataChange()
            session.viewOptions.animatedTextures = false
            session.viewOptions.clouds = false
            session.viewOptions.weatherMode = .clear
            session.viewOptions.fluidFog = true
            session.viewOptions.waterFog = true
            XCTAssertFalse(session.showsScene)
            session.environment.connect(editing.document)
            let view = MetalViewport(session: session)
            view.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
            let target = try SceneCapture.texture(in: session, width: 64, height: 40)
            let camera = CameraSnapshot(position: point.vector + SIMD3(repeating: 0.5), forward: SIMD3(0, 0, 1), aspect: 1.6, inputAt: nil)
            let pending = try XCTUnwrap(view.presentationFrame(texture: target, camera: camera))
            XCTAssertEqual(pending.fog, .zero)
            XCTAssertNil(view.presentationFrame(texture: target, camera: camera))
            let changed = expectation(description: "Environment completion wakes the viewport activity")
            withObservationTracking {
                XCTAssertEqual(view.frameActivity, .onDemand)
            } onChange: {
                changed.fulfill()
            }
            let before = session.environment.revision
            await session.environment.waitUntilIdle()
            await fulfillment(of: [changed], timeout: 1)
            XCTAssertGreaterThan(session.environment.revision, before)
            let ready = try XCTUnwrap(view.presentationFrame(texture: target, camera: camera))
            XCTAssertGreaterThan(ready.fog.w, 0)
            XCTAssertNil(view.presentationFrame(texture: target, camera: camera))
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
    }

    private func camera(_ position: SIMD3<Double>) -> CameraSnapshot {
        CameraSnapshot(position: position, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
    }

    private func fluidColumn(_ kind: String, at point: BlockPosition) -> ChunkColumn {
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[point.index] = 1
        return ChunkColumn(
            address: point.column, dataVersion: 3955,
            sections: [
                point.section: SectionPage(y: point.section, palette: [.air, .init(name: "minecraft:" + kind, properties: ["level": "0"])], indices: indices)
            ],
            sourceBytes: 0, fingerprint: 0,
            biomes: [point.section: BiomePage(palette: ["minecraft:swamp"], indices: [UInt16](repeating: 0, count: 64))])
    }

    private func world(_ column: ChunkColumn) -> WorldDocument {
        WorldDocument(world: URL(fileURLWithPath: "/in-memory/camera-environment")) { address in
            DocumentSource(
                column: address == column.address ? column : ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0),
                digest: Data([1]))
        }
    }
}

private actor CameraEnvironmentReadGate {
    private let column: ChunkColumn
    private let began: XCTestExpectation
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    init(column: ChunkColumn, began: XCTestExpectation) {
        self.column = column
        self.began = began
    }

    func read(_ address: ColumnAddress) async -> DocumentSource? {
        if !released {
            began.fulfill()
            await withCheckedContinuation { waiter = $0 }
        }
        return DocumentSource(column: column, digest: Data([1]))
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}
