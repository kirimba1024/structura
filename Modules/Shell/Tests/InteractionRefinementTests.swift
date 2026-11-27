import Analysis
import Concurrency
import Document
import Editing
import MapsCore
import Meshing
import Rendering
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Shell
@testable import WorldModel

final class InteractionRefinementTests: XCTestCase {
    func testIndependentFluidFogSwitchesKeepTheCombinedMenuConsistent() {
        var value = ViewOptions()
        value.setWaterFog(false)
        XCTAssertFalse(value.waterFogEnabled)
        XCTAssertTrue(value.lavaFogEnabled)
        XCTAssertTrue(value.fluidFog)
        value.setLavaFog(false)
        XCTAssertFalse(value.waterFogEnabled)
        XCTAssertFalse(value.lavaFogEnabled)
        XCTAssertFalse(value.fluidFog)
        value.setWaterFog(true)
        XCTAssertTrue(value.waterFogEnabled)
        XCTAssertFalse(value.lavaFogEnabled)
        XCTAssertTrue(value.fluidFog)
        value.setFluidFog(false)
        XCTAssertFalse(value.waterFogEnabled)
        XCTAssertFalse(value.lavaFogEnabled)
        value.setFluidFog(true)
        XCTAssertTrue(value.waterFogEnabled)
        XCTAssertTrue(value.lavaFogEnabled)
    }

    func testTimeEstimateRestartsWhenTheWorkChanges() throws {
        let progress = LoadingProgress(name: "Terrain", step: LoadingStep(title: "Chunks", total: 100), at: 0)
        XCTAssertNil(progress.snapshot.remaining)
        progress.update(LoadingStep(title: "Chunks", completed: 20, total: 100), at: 2)
        XCTAssertEqual(try XCTUnwrap(progress.snapshot.remaining), 8, accuracy: 0.001)
        progress.update(LoadingStep(title: "Chunks", completed: 10, total: 100), at: 3)
        XCTAssertNil(progress.snapshot.remaining)
        progress.update(LoadingStep(title: "Chunks", completed: 20, total: 120), at: 4)
        XCTAssertNil(progress.snapshot.remaining)
        progress.update(LoadingStep(title: "Saving"), at: 5)
        XCTAssertNil(progress.snapshot.remaining)
        progress.finish(.completed, at: 6)
        XCTAssertEqual(progress.snapshot.remaining, 0)
        XCTAssertEqual(OperationTime.format(71), "1m 11s")
        XCTAssertEqual(OperationTime.format(3661), "1h 1m 1s")
        XCTAssertEqual(OperationTime.format(0.2, roundUp: true), "1s")
    }

    func testPinchChangesDistanceAndKeepsRotation() {
        var orbit = ModelOrbit()
        let azimuth = orbit.azimuth
        let elevation = orbit.elevation
        orbit.magnify(0.5)
        XCTAssertEqual(orbit.scale, 1.5)
        orbit.magnify(-0.5)
        XCTAssertEqual(orbit.scale, 0.75)
        orbit.magnify(.nan)
        orbit.magnify(-2)
        XCTAssertEqual(orbit.scale, 0.75)
        XCTAssertEqual(orbit.azimuth, azimuth)
        XCTAssertEqual(orbit.elevation, elevation)
    }

    @MainActor func testEachCornerMovesIndependentlyAcrossTheOtherCorner() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let document = WorldDocument(world: root) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        let a = BlockPosition(x: -2, y: 4, z: 6)
        let b = BlockPosition(x: 8, y: 9, z: 12)
        editing.setCorner(a, second: false)
        editing.setCorner(b, second: true)
        editing.shiftCorner(second: false, axis: .x, by: 20)
        XCTAssertEqual(editing.cornerA?.x, 18)
        XCTAssertEqual(editing.cornerB, b)
        XCTAssertEqual(editing.selection?.lower.x, 8)
        editing.setCornerCoordinate(-10, second: true, axis: .z)
        XCTAssertEqual(editing.cornerB?.z, -10)
        XCTAssertEqual(editing.cornerA?.z, 6)
        editing.shiftCorner(second: false, axis: .y, by: 3000)
        XCTAssertEqual(editing.cornerA?.y, editing.height.maximum - 1)
        editing.shiftCorner(second: false, axis: .x, by: Int.max)
        XCTAssertEqual(editing.cornerA?.x, 18)
        await editing.projections.waitUntilIdle()
    }

    @MainActor func testFluidEffectDefaultsOnAndTheSwitchPersists() {
        let preferences = WorkspacePreferences()
        XCTAssertTrue(preferences.view.fluidFog)
        var options = preferences.view
        options.fluidFog = false
        preferences.view = options
        XCTAssertFalse(preferences.view.fluidFog)
        XCTAssertTrue(WorkspacePreferences().view.fluidFog)
    }

    @MainActor func testCameraEnvironmentFollowsTheEyeAndForgetsThePreviousWorld() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        let column = ChunkColumn(
            address: ColumnAddress(x: 0, z: 0), dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [water], indices: Array(repeating: 0, count: 4096))], sourceBytes: 0, fingerprint: 0)
        let document = WorldDocument(world: root) { address in
            address == column.address ? DocumentSource(column: column, digest: Data()) : nil
        }
        let environment = CameraEnvironment()
        func camera(_ position: SIMD3<Double>) -> CameraSnapshot {
            CameraSnapshot(position: position, forward: SIMD3(0, 0, 1), aspect: 1, inputAt: nil)
        }
        let eye = SIMD3<Double>(1.5, 15.5, 1.5)
        environment.connect(document)
        XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true), .zero)
        await environment.waitUntilIdle()
        XCTAssertGreaterThan(environment.fog(for: camera(eye), revision: 0, enabled: true).w, 0)
        XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true, water: false, lava: true), .zero)
        XCTAssertGreaterThan(environment.fog(for: camera(eye), revision: 0, enabled: true, water: true, lava: false).w, 0)
        XCTAssertEqual(environment.fog(for: camera(SIMD3(1.5, 15.99, 1.5)), revision: 0, enabled: true), .zero)
        XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: false), .zero)
        XCTAssertEqual(environment.fog(for: camera(SIMD3(32, 15.5, 1)), revision: 0, enabled: true), .zero)
        await environment.waitUntilIdle()
        XCTAssertEqual(environment.fog(for: camera(SIMD3(32, 15.5, 1)), revision: 0, enabled: true), .zero)
        environment.connect(nil)
        XCTAssertEqual(environment.fog(for: camera(eye), revision: 0, enabled: true), .zero)
    }

    func testFluidDetectionUsesEyeHeightAndRecognizesLavaAndWaterloggedBlocks() {
        let point = BlockPosition(x: -1, y: 15, z: -1)
        func sample(_ state: BlockState, above: Bool = false) -> FluidImmersion {
            var sections = [0: SectionPage(y: 0, palette: [state], indices: Array(repeating: 0, count: 4096))]
            if above { sections[1] = SectionPage(y: 1, palette: [state], indices: Array(repeating: 0, count: 4096)) }
            let column = ChunkColumn(address: point.column, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0)
            return FluidImmersion.sample(point, column: column, colors: nil)
        }
        let water = BlockState(name: "minecraft:water", properties: ["level": "0"])
        XCTAssertTrue(sample(water).contains(SIMD3(-0.5, 15.8, -0.5)))
        XCTAssertFalse(sample(water).contains(SIMD3(-0.5, 15.95, -0.5)))
        XCTAssertTrue(sample(water, above: true).contains(SIMD3(-0.5, 15.95, -0.5)))
        XCTAssertFalse(sample(water).contains(SIMD3(0.5, 15.5, -0.5)))
        XCTAssertEqual(sample(BlockState(name: "minecraft:lava", properties: [:])).kind, 2)
        XCTAssertEqual(sample(BlockState(name: "minecraft:kelp", properties: [:])).kind, 1)
        XCTAssertEqual(sample(BlockState(name: "minecraft:oak_slab", properties: ["waterlogged": "true"])).kind, 1)
        XCTAssertFalse(sample(BlockState(name: "minecraft:stone", properties: [:])).contains(SIMD3(-0.5, 15.5, -0.5)))
        XCTAssertLessThan(sample(water).fog.w, sample(BlockState(name: "minecraft:lava", properties: [:])).fog.w)
    }
}
