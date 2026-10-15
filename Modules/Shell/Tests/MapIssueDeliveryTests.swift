import Assets
import Document
import Maps
import Streaming
import TestSupport
import WorldModel
import XCTest
@testable import Shell

@MainActor final class MapIssueDeliveryTests: XCTestCase {
    func testMapIssuesReachTheVisibleLogAndRetiredMapsRejectLateFailures() async throws {
        let fixture = try SaveWorldFixture(); defer { fixture.remove() }
        let store = WorldStore(world: fixture.world)
        let document = WorldDocument(world: fixture.world) { try await store.documentSource($0) }
        let maps = MapSession(),issues = IssueLog(directory: nil)
        await maps.connect(store: store,materials: MaterialLibrary(textures: [],layers: [:]),height: .overworld,document: document,bounds: nil) {
            issues.report($0.description,code: "map.preparation")
        }
        let file = fixture.world.appendingPathComponent("region/r.0.0.mca")
        var bytes = try Data(contentsOf: file)
        let offset = (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2]))*4096
        bytes[offset+4] = 3; bytes[offset+5] = 127
        try bytes.write(to: file)
        _ = try await store.source(SaveWorldFixture.first)
        _ = try await store.cartographyColumns([SaveWorldFixture.first])
        XCTAssertEqual(issues.issues.count,1)
        XCTAssertTrue(issues.issues[0].text.contains("Map chunk 0, 0"))
        XCTAssertTrue(issues.issues[0].text.contains("NBT root must be a compound"))
        let retired = maps.retire()
        await store.reportMapIssue(MapIssue(WorldError.invalid("Late failure"),at: SaveWorldFixture.neighbor))
        await retired.value
        XCTAssertEqual(issues.issues.count,1)
    }
}
