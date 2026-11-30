import Assets
import Concurrency
import Document
import Editing
import Formats
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell

@MainActor final class TerrainLoadFeedbackTests: XCTestCase {
    func testCorruptRegionFinishesOpeningWithExactFailuresAndRetryPreservesHealthyTerrain() async throws {
        let fixture = try TerrainFailureScenario()
        defer { fixture.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
        session.open(fixture.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let coordinator = try XCTUnwrap(session.coordinator, session.details)
        let failed = try await waitForTerrain(coordinator)
        await Task.yield()
        XCTAssertEqual(failed.errors.count, 12)
        XCTAssertGreaterThan(session.terrainErrors, failed.errors.count)
        XCTAssertEqual(failed.failed, session.terrainErrors)
        XCTAssertEqual(failed.processed, failed.requested)
        let corrupt = TerrainCoordinator.addresses(around: SIMD3(504, 30, 8), radius: 512).filter { (32..<64).contains($0.x) && (0..<32).contains($0.z) }
        XCTAssertEqual(failed.failed, corrupt.count)
        XCTAssertEqual(session.progress, 1)
        session.camera.speed = 512
        let failedView = SceneLoadingState(session: session)
        XCTAssertTrue(failedView.canRetryTerrain)
        let missing = fixture.world.appendingPathComponent("missing-world")
        session.open(missing, kind: .world)
        XCTAssertFalse(SceneLoadingState(session: session).canRetryTerrain)
        session.cancelOpening()
        await session.waitForOpening()
        XCTAssertTrue(session.coordinator === coordinator)
        XCTAssertEqual(session.flightSpeed, 512)
        XCTAssertTrue(SceneLoadingState(session: session).canRetryTerrain)
        session.open(missing, kind: .world)
        await session.waitForOpening()
        XCTAssertNotNil(session.openingFailure)
        XCTAssertTrue(session.coordinator === coordinator)
        XCTAssertEqual(session.flightSpeed, 512)
        session.dismissOpeningFailure()
        let retained = SceneLoadingState(session: session)
        XCTAssertEqual(retained.title, "Terrain incomplete")
        XCTAssertEqual(retained.messages, failedView.messages)
        XCTAssertTrue(retained.canRetryTerrain)
        XCTAssertEqual(session.loading?.snapshot.outcome, .failed)
        XCTAssertEqual(session.terrainLoading?.snapshot.outcome, .failed)
        XCTAssertNil(failed.completeRadiusMilliseconds)
        let healthy = failed.loaded
        XCTAssertGreaterThan(healthy, 0)
        XCTAssertThrowsError(try AnvilReader(world: fixture.world).read(TerrainFailureScenario.unfinished)) { error in
            guard case WorldError.notGenerated = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let healthyBytes = try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca"))
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 481, y: 1, z: 1)
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        editing.perform { document, id in try await document.fill(BlockSelection(point, point), with: glass, id: id) }
        await editing.waitForAction()
        _ = try await waitForTerrain(coordinator)
        try fixture.repair()
        await coordinator.retry()
        let retried = try await waitForTerrain(coordinator)
        await Task.yield()
        XCTAssertTrue(retried.errors.isEmpty)
        XCTAssertEqual(session.terrainErrors, 0)
        XCTAssertEqual(session.progress, 1)
        XCTAssertEqual(session.terrainLoading?.snapshot.outcome, .completed)
        XCTAssertEqual(retried.loaded, healthy + 1)
        XCTAssertEqual(retried.loaded + retried.missing, retried.requested)
        XCTAssertNotNil(retried.completeRadiusMilliseconds)
        XCTAssertTrue(editing.hasUnsavedChanges)
        let placed = try await editing.document.column(point.column)
        XCTAssertEqual(placed?.sections[0]?.state(1, 1, 1), glass)
        editing.undo()
        await editing.waitForAction()
        let restored = try await editing.document.column(point.column)
        XCTAssertEqual(restored?.sections[0]?.state(1, 1, 1).name, "minecraft:stone")
        XCTAssertEqual(try Data(contentsOf: fixture.world.appendingPathComponent("region/r.0.0.mca")), healthyBytes)
        print(
            "TERRAIN_FAILURE requested=\(failed.requested) loaded=\(failed.loaded) missing=\(failed.missing) failed=\(failed.failed) messages=\(failed.errors.count) retried_loaded=\(retried.loaded)"
        )
        let replacement = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: replacement) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(32)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: replacement.appendingPathComponent("level.dat"))
        session.open(replacement, preparedMaterials: try XCTUnwrap(session.sceneMaterials), kind: .world)
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure)
        XCTAssertFalse(session.coordinator === coordinator)
        XCTAssertEqual(session.flightSpeed, 64)
        XCTAssertEqual(session.camera.position, SIMD3(8, 40, 0))
        await session.shutdown()
    }
}

struct TerrainFailureScenario {
    static let unfinished = ColumnAddress(x: 28, z: 1)
    let world: URL
    private let template: NBTCompound

    init() throws {
        world = try makeTestWorld()
        let source = try XCTUnwrap(AnvilReader(world: world).source(.init(x: 0, z: 0)))
        var reader = NBTReader(try AnvilReader.payload(source))
        template = try SaveWorldFixture.fields(reader.read())
        let healthy = ColumnAddress(x: 30, z: 0)
        try AnvilWriter.write(
            [healthy: payload(healthy), Self.unfinished: payload(Self.unfinished, status: "minecraft:carvers")], to: world.appendingPathComponent("region"))
        try Data([1]).write(to: world.appendingPathComponent("region/r.1.0.mca"))
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(504), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
    }

    func repair() throws {
        try FileManager.default.removeItem(at: world.appendingPathComponent("region/r.1.0.mca"))
        let address = ColumnAddress(x: 32, z: 0)
        try AnvilWriter.write([address: payload(address)], to: world.appendingPathComponent("region"))
    }

    func remove() { try? FileManager.default.removeItem(at: world) }

    private func payload(_ address: ColumnAddress, status: String = "minecraft:full") throws -> Data {
        var fields = template
        fields["xPos"] = .int(Int32(address.x))
        fields["zPos"] = .int(Int32(address.z))
        fields["Status"] = .string(status)
        return try NBTWriter.encode(.compound(fields))
    }
}
