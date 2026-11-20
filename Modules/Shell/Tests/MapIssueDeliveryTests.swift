import Assets
import Concurrency
import Document
import Maps
import Streaming
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class MapIssueDeliveryTests: XCTestCase {
    func testFailedPointResolutionKeepsCameraSelectionAndMapOpen() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        var bytes = try Data(contentsOf: scenario.world.appendingPathComponent("region/r.0.0.mca"))
        bytes.replaceSubrange(0..<4, with: Data([0, 0, 1, 1]))
        try bytes.write(to: scenario.world.appendingPathComponent("region/r.2.0.mca"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        editing.select(BlockSelection(.init(x: 1, y: 1, z: 1), .init(x: 2, y: 2, z: 2)))
        session.toggleMap()
        XCTAssertTrue(session.maps.shown)
        let camera = session.camera.position
        let selection = editing.selectionModel.snapshot
        let previousFailures = WorkScheduler.shared.report().categories.first { $0.name == "World reading" }?.failed ?? 0
        for teleport in [false, true] {
            session.mapClick(.init(x: 1025, y: 3, z: 1), teleport: teleport, exact: false, projection: .top)
            await session.maps.waitForPicking()
            XCTAssertEqual(session.camera.position, camera)
            XCTAssertEqual(editing.selectionModel.snapshot, selection)
            XCTAssertTrue(session.maps.shown)
            XCTAssertTrue(session.maps.pointFailure?.contains("Map chunk 64, 0") == true)
            XCTAssertEqual(session.maps.status(.top), session.maps.pointFailure)
            XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Map chunk 64, 0") })
        }
        let recorded = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                (WorkScheduler.shared.report().categories.first { $0.name == "World reading" }?.failed ?? 0) >= previousFailures + 2
            }, object: nil)
        await fulfillment(of: [recorded], timeout: 5)
        let report = WorkScheduler.shared.report()
        let metrics = try XCTUnwrap(report.categories.first { $0.name == "World reading" })
        XCTAssertEqual(metrics.failed, previousFailures + 2)
        let native = WorldError.invalid("Invalid region sector") as NSError
        let reason = try XCTUnwrap(metrics.failureReasons?.first { $0.domain == native.domain && $0.code == native.code })
        XCTAssertGreaterThanOrEqual(reason.count, 2)
        XCTAssertEqual(reason.message, "Invalid region sector")
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("Invalid region sector") && $0.occurrences == 2 })
        let exported = try SessionReport(
            source: nil, camera: camera, renderer: nil, terrain: nil, document: nil, opening: nil, saving: nil, execution: report
        ).encode()
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let execution = try XCTUnwrap(root["execution"] as? [String: Any])
        let categories = try XCTUnwrap(execution["categories"] as? [[String: Any]])
        let category = try XCTUnwrap(categories.first { $0["name"] as? String == "World reading" })
        let reasons = try XCTUnwrap(category["failureReasons"] as? [[String: Any]])
        XCTAssertTrue(reasons.contains { $0["message"] as? String == "Invalid region sector" })
        await session.shutdown()
    }

    func testWorldReadingKeepsTheReadCauseAndRetriesTheSameStoreAfterRegionRepair() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        let original = try Data(contentsOf: file)
        var invalid = original
        invalid.replaceSubrange(0..<4, with: Data([0, 0, 1, 1]))
        try invalid.write(to: file)
        let scheduler = WorkScheduler()
        let pool = WorkPool(name: "World reading", count: 1, scheduler: scheduler)
        let store = WorldStore(world: fixture.world, io: pool)
        for _ in 0..<2 {
            do {
                _ = try await store.source(SaveWorldFixture.first)
                XCTFail("Invalid region was read")
            } catch { XCTAssertEqual(error.localizedDescription, "Invalid region sector") }
        }
        try original.write(to: file)
        let repaired = try await store.source(SaveWorldFixture.first)
        XCTAssertNotNil(repaired)
        let report = try await pool.run { scheduler.report() }
        let metrics = try XCTUnwrap(report.categories.first)
        XCTAssertEqual(metrics.failed, 2)
        XCTAssertEqual(metrics.failureReasons?.first?.message, "Invalid region sector")
        XCTAssertEqual(metrics.failureReasons?.first?.count, 2)
        XCTAssertGreaterThanOrEqual(metrics.completed, 1)
    }

    func testMapIssuesReachTheVisibleLogAndRetiredMapsRejectLateFailures() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let store = WorldStore(world: fixture.world)
        let document = WorldDocument(world: fixture.world) { try await store.documentSource($0) }
        let maps = MapSession()
        let issues = IssueLog(directory: nil)
        await maps.connect(store: store, materials: MaterialLibrary(textures: [], layers: [:]), height: .overworld, document: document, bounds: nil) {
            issues.report($0.description, code: "map.preparation")
        }
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        var bytes = try Data(contentsOf: file)
        let offset = (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])) * 4096
        bytes[offset + 4] = 3
        bytes[offset + 5] = 127
        try bytes.write(to: file)
        _ = try await store.source(SaveWorldFixture.first)
        _ = try await store.cartographyColumns([SaveWorldFixture.first])
        XCTAssertEqual(issues.issues.count, 1)
        XCTAssertTrue(issues.issues[0].text.contains("Map chunk 0, 0"))
        XCTAssertTrue(issues.issues[0].text.contains("NBT root must be a compound"))
        let retired = maps.retire()
        await store.reportMapIssue(MapIssue(WorldError.invalid("Late failure"), at: SaveWorldFixture.neighbor))
        await retired.value
        XCTAssertEqual(issues.issues.count, 1)
    }
}
