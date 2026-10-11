import WorldModel
import Assets
import Geometry
import Rendering
@testable import WorldModel
import XCTest
import Metal
import QuartzCore
@testable import Shell

final class RenderingTests: XCTestCase {
    func testFinishRejectsAnUnsubmittedCaptureAndLateTerrain() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: CACurrentMediaTime())
        let address = ColumnAddress(x: 0,z: 0)
        _ = await renderer.retain([address],revision: 1)
        await renderer.capture(to: FileManager.default.temporaryDirectory.appendingPathComponent("unsubmitted.png"))
        await renderer.finish()
        let packet = TerrainPacket(address: address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        let accepted = try await renderer.install(packet)
        XCTAssertNil(accepted)
        let data = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String:Any])
        XCTAssertEqual(report["gpu_in_flight"] as? Int,0)
        XCTAssertEqual(report["capture_pending"] as? Bool,false)
        XCTAssertEqual(report["capture_or_gpu_error"] as? String,"Requested frame capture was not submitted")
    }
}

extension RenderingTests {
    func testAtomicReplacementRejectsStaleNeighborWithoutDiscardingCoverage() async throws {
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone",rgba: [UInt8](repeating: 255,count: 1024))],layers: ["stone":0])
        let renderer = try MetalRenderer(device: device,materials: materials,openedAt: CACurrentMediaTime())
        let a = ColumnAddress(x: 0,z: 0), b = a.offset(1,0)
        func packet(_ address: ColumnAddress) -> TerrainPacket {
            TerrainPacket(address: address,opaque: [],translucent: [],minimumY: 0,maximumY: 16,sourceFingerprint: 0,approximateStates: [])
        }
        _ = await renderer.retain([a,b],revision: 1)
        let initial = try await renderer.install([packet(a),packet(b)],documentRevision: 0)
        XCTAssertEqual(initial,1)
        await renderer.invalidate([a,b],documentRevision: 2)
        let stale = try await renderer.install([packet(a),packet(b)],documentRevision: 1)
        XCTAssertNil(stale)
        let reportData = await renderer.report()
        let report = try XCTUnwrap(JSONSerialization.jsonObject(with: reportData) as? [String:Any])
        XCTAssertEqual(report["resident_columns"] as? Int,2)
        let accepted = try await renderer.install([packet(a),packet(b)],documentRevision: 2)
        XCTAssertEqual(accepted,1)
        let late = try await renderer.install([packet(a)],documentRevision: 0)
        XCTAssertNil(late)
        let resident = await renderer.retain([a,b],revision: 2)
        XCTAssertEqual(resident,[a,b])
        await renderer.finish()
    }
}
