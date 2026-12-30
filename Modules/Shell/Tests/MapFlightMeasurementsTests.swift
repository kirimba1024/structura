import Assets
import Document
import Maps
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

@MainActor final class MapFlightMeasurementsTests: XCTestCase {
    func testProjectionBlockStepsKeepKnownSurfaceAndReuseReadTerrain() async throws {
        let fixture = try MapFlightFixture()
        defer { fixture.remove() }
        try await fixture.measure()
    }
}

@MainActor private final class MapFlightFixture {
    let path: String?
    let world: URL
    let draft: URL
    let start: SIMD3<Double>
    let materials: MaterialLibrary
    let store: WorldStore
    let document: WorldDocument
    let maps = MapSession()
    private var before = (reads: 0, hits: 0, bytes: 0, decodes: 0)
    private var samples: [Double] = []

    init() throws {
        path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        draft = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        start = path == nil ? SIMD3(8, 60, 8) : SIMD3(-371, 128, -371)
        materials = try path == nil ? MaterialLibrary(textures: [], layers: [:]) : TestResources.materials()
        store = WorldStore(world: world)
        let store = store
        document = WorldDocument(world: world) { try await store.documentSource($0) }
    }

    func measure() async throws {
        try await prepare()
        for i in 0..<12 { try await step(i) }
        try await verifyAndReport()
        await maps.retire().value
    }

    private func prepare() async throws {
        let center = ColumnAddress(x: Int(floor(start.x / 16)), z: Int(floor(start.z / 16)))
        for z in -6...6 { for x in -6...6 { _ = try await store.read(center.offset(x, z)) } }
        await maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        before = await store.statistics()
    }

    private func step(_ i: Int) async throws {
        let position = start + SIMD3(Double(i), 0, Double(i))
        let began = ProcessInfo.processInfo.systemUptime
        maps.update(position: position, sideVisible: true)
        await maps.waitUntilIdle()
        samples.append((ProcessInfo.processInfo.systemUptime - began) * 1000)
        for plane in maps.crossSections {
            XCTAssertEqual(plane.frame?.geometry?.plane, Int(floor(position[plane.projection.depthAxis])))
            XCTAssertTrue(plane.frame?.geometry?.startsAtPlane == true)
        }
        try await verifyCoverage()
    }

    private func verifyCoverage() async throws {
        if path == nil {
            let surface = try XCTUnwrap(maps.surfaceFrame)
            let geometry = try XCTUnwrap(surface.geometry)
            let stone = geometry.coordinate(BlockPosition(x: 8, y: 15, z: 8))
            XCTAssertEqual(surface.known?[stone.x + stone.y * geometry.width], 255)
        }
        let data = try await maps.diagnostics()
        let diagnostics = try JSONDecoder().decode(MapDiagnostics.self, from: data)
        XCTAssertEqual(diagnostics.history?.missingKnownColumns, 0)
        XCTAssertEqual(diagnostics.history?.source.pending, 0)
    }

    private func verifyAndReport() async throws {
        let after = await store.statistics()
        XCTAssertEqual(after.reads, before.reads)
        XCTAssertEqual(after.decodes, before.decodes)
        let diagnostics = try JSONSerialization.jsonObject(with: await maps.diagnostics())
        let report: [String: Any] = [
            "scenario":
                "Surface and two camera-plane projections; 12 diagonal one-block steps; predecoded 13 × 13 columns; headless publication without GPU present",
            "world": path == nil ? "synthetic fixture" : "A (read-only)", "first_ms": samples[0], "moving_ms": Array(samples.dropFirst()),
            "new_reads": after.reads - before.reads, "new_decodes": after.decodes - before.decodes, "maps": diagnostics,
        ]
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif
        let file = URL(fileURLWithPath: "/tmp/structura-map-flight-\(configuration).json")
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: file)
        print("MAP_FLIGHT_REPORT \(file.path)")
    }

    func remove() {
        try? FileManager.default.removeItem(at: draft)
        if path == nil { try? FileManager.default.removeItem(at: world) }
    }
}
