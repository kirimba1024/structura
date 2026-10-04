import XCTest
@testable import Structura

final class MapSourceAuditTests: XCTestCase {
    func testMeasureSourceDecodeAndSurfaceSeparately() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_STAGE_WORLD"] else { return }
        let reader = AnvilReader(world: URL(fileURLWithPath: path))
        let materials = try MaterialLibrary.load(from: LaunchOptions([]).assetURL())
        let result = try await WorkPool(name: "Map stage measurement",count: 1).run {
            var samples: [[String: Any]] = [],ungenerated = 0
            let center = ColumnAddress(x: 52,z: 42)
            for z in -8...8 { for x in -8...8 where x*x+z*z <= 64 {
                let address = center.offset(x,z)
                let started = ProcessInfo.processInfo.systemUptime
                guard let source = try reader.source(address) else { continue }
                let read = ProcessInfo.processInfo.systemUptime
                let column: ChunkColumn
                do { column = try AnvilReader.decode(source,address: address) }
                catch WorldError.notGenerated { ungenerated += 1; continue }
                let decoded = ProcessInfo.processInfo.systemUptime
                var colors: [BlockState: UInt32] = [:]
                let tile = MapOverviewColumn.build(column,materials: materials,colors: &colors,includeVolume: false)
                guard tile.surface?.count == 256,tile.heights?.count == 256 else { throw WorldError.invalid("Surface preparation returned an incomplete column") }
                samples.append(["read_ms":(read-started)*1000,"decode_ms":(decoded-read)*1000,
                    "surface_ms":(ProcessInfo.processInfo.systemUptime-decoded)*1000,"source_bytes":source.payload.count])
            } }
            return try JSONSerialization.data(withJSONObject: ["scope":"Sequential source read, decode and 16² Surface preparation; local R8 around 843/674; real client materials; no scene, GPU present or OS cache reset",
                "configuration":"Release required for performance comparison","samples":samples,"ungenerated":ungenerated],options: [.prettyPrinted,.sortedKeys])
        }
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
        XCTAssertFalse((report["samples"] as? [[String: Any]] ?? []).isEmpty)
        try result.write(to: URL(fileURLWithPath: "/tmp/structura-map-stage-measurement.json"))
    }

    func testSourceErrorsRemainVisibleAndTerrainReadsDoNotRequireEntityFiles() async throws {
        guard let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_AUDIT_WORLD"] else { return }
        let store = WorldStore(world: URL(fileURLWithPath: path))
        let catalog = try await store.mapCatalog()
        var errors: [String: Int] = [:],complete = 0,ungenerated = 0
        for address in catalog.keys.sorted().prefix(8192) {
            do { if try await store.readTerrain(address) != nil { complete += 1 } }
            catch WorldError.notGenerated { ungenerated += 1 }
            catch { errors[error.localizedDescription,default: 0] += 1 }
        }
        print("MAP_SOURCE_AUDIT complete \(complete), ungenerated \(ungenerated), errors \(errors)")
        try JSONSerialization.data(withJSONObject: ["complete":complete,"ungenerated":ungenerated,"errors":errors],options: [.sortedKeys]).write(to: URL(fileURLWithPath: "/tmp/structura-map-source-audit.json"))
        XCTAssertTrue(errors.isEmpty)
    }
}
