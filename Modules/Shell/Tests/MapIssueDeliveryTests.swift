import Assets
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
        let offset = (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])) * 4096
        bytes[offset + 4] = 3
        bytes[offset + 5] = 127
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
        await session.shutdown()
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
