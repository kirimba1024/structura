import Analysis
import Document
import Meshing
import WorldModel
import XCTest

@MainActor final class ProjectionVolumeTests: XCTestCase {
    func testProtectedAirRemainsDistinctFromBuildingBlocks() throws {
        let source = courtyard()
        let sheet = try SelectionProjections.render(source, origin: .zero, materials: nil, coloring: .blocks, layers: [.envelope], scope: .structure)
        let overlay = try XCTUnwrap(sheet.volumeOverlay)
        let field = try XCTUnwrap(overlay.field)
        func cell(_ x: Int, _ y: Int, _ z: Int) -> UInt8 {
            let x = x - overlay.origin.x
            let y = y - overlay.origin.y
            let z = z - overlay.origin.z
            return field.cells[x + z * field.size.x + y * field.size.x * field.size.z]
        }
        XCTAssertEqual(cell(4, 2, 4) & 17, 1)
        XCTAssertEqual(cell(1, 2, 4) & 17, 17)
        XCTAssertEqual(source.state(.init(x: 4, y: 2, z: 4)), .air)
        XCTAssertTrue(field.cells.contains { $0 & 2 != 0 })
        XCTAssertTrue(field.cells.contains { $0 & 4 != 0 })
    }

    func testLayerSwitchesAndSectionReuseMasksAndPreserveTheSixWholeViews() async throws {
        let source = courtyard()
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/volume-study")) { _ in nil }
        let session = ProjectionSession(document: document, scope: .structure)
        session.mode = .sides
        session.layers = [.envelope]
        session.showVirtual(source)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        let identity = try XCTUnwrap(session.volumeOverlay?.field?.id)
        for layer: ProjectionLayers in [.aura, .cavern, [.envelope, .aura, .cavern, .ground]] {
            session.layers = layer
            await session.waitUntilIdle()
            XCTAssertNil(session.failure, session.status)
            XCTAssertEqual(session.volumeOverlay?.field?.id, identity)
        }
        let before = try XCTUnwrap(session.sheet).views.map(\.pixels)
        session.section = .init(axis: 1, position: 3)
        await session.waitUntilIdle()
        XCTAssertNil(session.failure, session.status)
        XCTAssertEqual(session.volumeOverlay?.field?.id, identity)
        XCTAssertEqual(session.sheet?.views.map(\.pixels), before)
        let overlay = try XCTUnwrap(session.volumeOverlay)
        XCTAssertTrue(overlay.parts.filter { $0.kind != 8 }.flatMap(\.points).allSatisfy { $0.y <= Float(3 - overlay.origin.y) })
        XCTAssertLessThanOrEqual(session.cachedSheetBytes, 32 << 20)
        XCTAssertEqual(source.indices, courtyard().indices)
        session.update(nil)
        XCTAssertNil(session.volumeOverlay)
        XCTAssertNil(session.sheet)
    }

    func testGroundReferenceDoesNotGrowWhenOuterLayersAreShown() throws {
        func ground(_ layers: ProjectionLayers) throws -> [SIMD3<Float>] {
            let sheet = try SelectionProjections.render(
                courtyard(), origin: .init(x: 30, y: 60, z: -10), materials: nil, coloring: .blocks, layers: layers, scope: .structure)
            let overlay = try XCTUnwrap(sheet.volumeOverlay)
            let part = try XCTUnwrap(overlay.parts.first { $0.kind == 8 })
            return part.points.map { SIMD3($0.x, $0.y, $0.z) + SIMD3<Float>(overlay.origin.vector) }
        }
        XCTAssertEqual(try ground([.ground]), try ground([.envelope, .aura, .cavern, .ground]))
    }

    private func courtyard() -> BlockClipboard {
        let size = SIMD3(9, 6, 9)
        var indices = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        for y in 0..<5 {
            for z in 1...7 {
                for x in 1...7 where y == 0 || x == 1 || x == 7 || z == 1 || z == 7 {
                    indices[x + z * size.x + y * size.x * size.z] = 1
                }
            }
        }
        return BlockClipboard(
            dataVersion: 3955, size: size, palette: [.air, .init(name: "minecraft:stone", properties: [:])], indices: indices, objects: [])
    }
}
