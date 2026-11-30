import Assets
import Document
import Editing
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class LavaCameraEnvironmentTests: XCTestCase {
    func testRotationAtTheSameEyeEntersAndLeavesLavaAcrossChunkAndSectionEdges() async throws {
        for origin in [BlockPosition.zero, .init(x: -1, y: 15, z: -1), .init(x: 15, y: -1, z: 15)] {
            let document = world([origin + SIMD3(0, 0, 1): "lava"])
            let environment = CameraEnvironment()
            environment.connect(document)
            let eye = origin.vector + SIMD3(0.5, 0.4, 0.98)
            let forward = camera(eye)
            let backward = camera(eye, forward: SIMD3(0, 0, -1))
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true), .zero)
            await ready(environment, camera: forward)
            let lava = environment.fog(for: forward, revision: 0, enabled: true)
            XCTAssertEqual(lava.w, 0.2)
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: false), .zero)
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true, lava: false), .zero)
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true, water: false), lava)
            XCTAssertEqual(environment.fog(for: backward, revision: 0, enabled: true), .zero)
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true), lava)
            let insideLookingOut = camera(origin.vector + SIMD3(0.5, 0.4, 1.02), forward: SIMD3(0, 0, -1))
            XCTAssertEqual(environment.fog(for: insideLookingOut, revision: 0, enabled: true), .zero)
            environment.connect(nil)
        }
    }

    func testCornersTriggerLavaButWaterUsesOnlyTheEyeAndKeepsPriority() async throws {
        let cases: [(cells: [BlockPosition: String], camera: CameraSnapshot, kind: Int)] = [
            ([.init(x: 1, y: 0, z: 0): "lava"], camera(SIMD3(0.98, 0.4, 0.5)), 2),
            ([.zero: "lava"], camera(SIMD3(0.5, 0.9, 0.5)), 2),
            ([.init(x: 1, y: 0, z: 0): "water"], camera(SIMD3(0.98, 0.4, 0.5)), 0),
            ([.zero: "water"], camera(SIMD3(0.5, 0.9, 0.5)), 0),
            ([.zero: "water"], camera(SIMD3(0.5, 0.8, 0.5)), 1),
            ([.zero: "water", .init(x: 0, y: 0, z: 1): "lava"], camera(SIMD3(0.5, 0.4, 0.98)), 1),
            ([.zero: "lava"], camera(SIMD3(0.5, 0.92, 0.5), forward: simd_normalize(SIMD3(0, -1, 1))), 2),
        ]
        for value in cases {
            let environment = CameraEnvironment()
            environment.connect(world(value.cells))
            await ready(environment, camera: value.camera)
            let fog = environment.fog(for: value.camera, revision: 0, enabled: true)
            XCTAssertEqual(fog.w, value.kind == 2 ? 0.2 : value.kind == 1 ? 1 / 60.0 : 0)
            if value.kind == 1 {
                XCTAssertEqual(environment.fog(for: value.camera, revision: 0, enabled: true, water: false), .zero)
            }
            environment.connect(nil)
        }
    }

    func testNeighborLavaRefreshRetainsTheReadyResultAndRotationStillLeavesItImmediately() async throws {
        let point = BlockPosition(x: 8, y: 15, z: 16)
        let document = world([point: "lava"])
        let environment = CameraEnvironment()
        environment.connect(document)
        let eye = point.vector + SIMD3(0.5, 0.4, -0.02)
        let forward = camera(eye)
        let backward = camera(eye, forward: SIMD3(0, 0, -1))
        await ready(environment, camera: forward)
        let lava = environment.fog(for: forward, revision: 0, enabled: true)
        XCTAssertEqual(lava.w, 0.2)
        let removal = try await document.fill(BlockSelection(point, point), with: .air, id: UUID())
        XCTAssertEqual(environment.fog(for: forward, revision: removal.revision, enabled: true), lava)
        XCTAssertEqual(environment.fog(for: backward, revision: removal.revision, enabled: true), .zero)
        await ready(environment, camera: forward, revision: removal.revision)
        XCTAssertEqual(environment.fog(for: forward, revision: removal.revision, enabled: true), .zero)
        let undo = try await document.undo(id: UUID())
        await ready(environment, camera: forward, revision: undo.revision)
        XCTAssertEqual(environment.fog(for: forward, revision: undo.revision, enabled: true), lava)
        environment.connect(nil)
    }

    func testUnavailableCenterColumnDoesNotBlockLavaAtANearPlaneCorner() async {
        let eye = SIMD3(15.98, 15.5, 15.98)
        let forward = camera(eye)
        let backward = camera(eye, forward: SIMD3(0, 0, -1))
        let lava = BlockPosition(x: 16, y: 15, z: 16)
        let center = ColumnAddress(x: 0, z: 1)
        for malformed in [false, true] {
            let environment = CameraEnvironment()
            environment.connect(world([lava: "lava"], unavailable: (center, malformed)))
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true), .zero)
            await environment.waitUntilIdle()
            let beforeUnavailableRead = environment.revision
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true), .zero)
            await environment.waitUntilIdle()
            XCTAssertGreaterThan(environment.revision, beforeUnavailableRead)
            await ready(environment, camera: forward)
            XCTAssertEqual(environment.fog(for: forward, revision: 0, enabled: true).w, 0.2)
            XCTAssertEqual(environment.fog(for: backward, revision: 0, enabled: true), .zero)
            XCTAssertNil(environment.biome(at: SIMD3(15.98, 15.5, 16.03)))
            environment.connect(nil)
        }
    }

    func testViewportUsesCameraDirectionAndDrawsTheBoundaryFogOffscreen() async throws {
        let fixture = try EditorFeedbackFixture(size: SIMD3(8, 4, 8))
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        do {
            let editing = try XCTUnwrap(session.editing)
            if let coordinator = session.coordinator { await coordinator.finish(flushCache: false) }
            let point = BlockPosition(x: 0, y: 1, z: 1)
            XCTAssertTrue(
                editing.submit(
                    .edit(RegionEdit(selection: BlockSelection(point, point), state: .init(name: "minecraft:lava", properties: ["level": "0"]))),
                    immediately: true))
            await editing.waitForAction()
            session.viewOptions.fluidFog = true
            session.viewOptions.lavaFog = true
            session.viewOptions.animatedTextures = false
            session.viewOptions.clouds = false
            session.viewOptions.weatherMode = .clear
            session.environment.connect(editing.document)
            let view = MetalViewport(session: session)
            let texture = try SceneCapture.texture(in: session, width: 96, height: 96)
            let eye = point.vector + SIMD3(0.5, 0.4, -0.02)
            for direction in [SIMD3<Float>(0, 0, 1), SIMD3(0, 0, -1)] {
                let camera = camera(eye, forward: direction)
                await ready(session.environment, camera: camera, revision: editing.documentRevision)
                var frame = try XCTUnwrap(view.presentationFrame(texture: texture, camera: camera))
                frame.time = 0
                XCTAssertEqual(frame.fog.w, direction.z > 0 ? 0.2 : 0)
                let shown = try await SceneCapture.pixels(frame, in: session)
                frame.fog = .zero
                let clear = try await SceneCapture.pixels(frame, in: session)
                if direction.z > 0 { XCTAssertNotEqual(shown, clear) } else { XCTAssertEqual(shown, clear) }
            }
        } catch {
            await session.shutdown()
            throw error
        }
        await session.shutdown()
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
    }

    private func camera(_ eye: SIMD3<Double>, forward: SIMD3<Float> = SIMD3(0, 0, 1)) -> CameraSnapshot {
        CameraSnapshot(position: eye, forward: forward, aspect: 1, inputAt: nil)
    }

    private func ready(_ environment: CameraEnvironment, camera: CameraSnapshot, revision: UInt64 = 0) async {
        for _ in 0..<9 {
            _ = environment.fog(for: camera, revision: revision, enabled: true)
            await environment.waitUntilIdle()
        }
    }

    private func world(_ cells: [BlockPosition: String], unavailable: (address: ColumnAddress, malformed: Bool)? = nil) -> WorldDocument {
        var columns: [ColumnAddress: ChunkColumn] = [:]
        for (address, values) in Dictionary(grouping: cells, by: { $0.key.column }) {
            var sections: [Int: SectionPage] = [:]
            for (y, blocks) in Dictionary(grouping: values, by: { $0.key.section }) {
                var indices = [UInt16](repeating: 0, count: 4096)
                var palette: [BlockState] = [.air]
                for (point, kind) in blocks {
                    indices[point.index] = UInt16(palette.count)
                    palette.append(.init(name: "minecraft:" + kind, properties: ["level": "0"]))
                }
                sections[y] = SectionPage(y: y, palette: palette, indices: indices)
            }
            columns[address] = ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
        }
        let snapshot = columns
        return WorldDocument(world: URL(fileURLWithPath: "/in-memory/lava-camera-probes")) { address in
            if let unavailable, address == unavailable.address {
                if unavailable.malformed { throw WorldError.invalid("Broken near-plane center column") }
                return nil
            }
            return DocumentSource(
                column: snapshot[address] ?? ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0),
                digest: Data([1]))
        }
    }
}
