import Assets
import Foundation
import Meshing
import Streaming
import WorldModel
import XCTest

final class EntityColumnIndexTests: XCTestCase {
    func testPreparedWideGeometryFindsItsOwnerBeyondNeighborColumns() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let index = EntityColumnIndex()
        index.retain([address])
        index.remember(packet(address, from: -80, to: 80))
        let data: NBT = .compound(["id": .string("example:wide"), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let shape = EntityShape(origin: .zero, lower: SIMD3(-80, 0, 0.5), upper: SIMD3(80, 1, 0.5), faces: [points(from: -80, to: 80)], lines: [])
        var ray = BlockRay(origin: SIMD3(70, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
        ray.maximumDistance = 16
        ray.entityColumns = { index.columns(for: $0, limit: $1) }
        XCTAssertEqual(index.columns(for: ray, limit: 16), [address])
        let target = try await ray.target { owner in
            ChunkColumn(address: owner, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: owner == address ? [entity] : [])
        }
        guard case .entity(let selected) = target else { return XCTFail("Prepared geometry must expose its owner independently of the ray's neighbor columns") }
        XCTAssertEqual(selected, entity)
    }

    func testWorldOffsetsOcclusionAndGeometryReplacementUseActualBounds() {
        let owner = ColumnAddress(x: -4, z: 3)
        let index = EntityColumnIndex()
        index.retain([owner])
        index.remember(packet(owner, from: 1, to: 2))
        let ray = BlockRay(origin: SIMD3(-62.5, 0.5, 40), direction: SIMD3(0, 0, 1))
        XCTAssertEqual(index.columns(for: ray, limit: 20), [owner])
        XCTAssertTrue(index.columns(for: ray, limit: 5).isEmpty)
        index.remember(packet(owner, from: 10, to: 11))
        XCTAssertTrue(index.columns(for: ray, limit: 20).isEmpty)
        index.remember(packet(owner, from: 1, to: 2, entities: false))
        XCTAssertTrue(index.columns(for: ray, limit: 20).isEmpty)
    }

    func testRetentionInvalidationAndRetirementReleaseTheIndex() {
        let a = ColumnAddress(x: 0, z: 0)
        let b = ColumnAddress(x: 8, z: 0)
        let index = EntityColumnIndex()
        let ray = BlockRay(origin: SIMD3(1, 0.5, -4), direction: SIMD3(0, 0, 1))
        index.retain([a, b])
        index.remember(packet(a, from: 0, to: 2))
        index.remember(packet(b, from: -128, to: -126))
        XCTAssertEqual(index.columns(for: ray, limit: 10), [a, b].sorted())
        index.retain([a])
        XCTAssertEqual(index.columns(for: ray, limit: 10), [a])
        index.invalidate([a])
        XCTAssertTrue(index.columns(for: ray, limit: 10).isEmpty)
        index.remember(packet(a, from: 0, to: 2))
        index.stop()
        index.retain([a])
        index.remember(packet(a, from: 0, to: 2))
        XCTAssertTrue(index.columns(for: ray, limit: 10).isEmpty)
    }

    private func points(from lower: Float, to upper: Float) -> [SIMD3<Float>] {
        [SIMD3(lower, 0, 0.5), SIMD3(upper, 0, 0.5), SIMD3(upper, 1, 0.5), SIMD3(lower, 1, 0.5)]
    }

    private func packet(_ address: ColumnAddress, from lower: Float, to upper: Float, entities: Bool = true) -> TerrainPacket {
        let quad = ObjectQuad(points: points(from: lower, to: upper), uv: [.zero, .zero, .zero, .zero])
        return TerrainPacket(
            address: address, opaque: [], translucent: [], minimumY: 0, maximumY: 1, sourceFingerprint: 0, approximateStates: [], objects: [quad],
            entityRanges: entities ? [.init(key: Data([1]), quads: 0..<1)] : [])
    }
}
