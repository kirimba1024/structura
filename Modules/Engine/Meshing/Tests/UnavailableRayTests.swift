import Meshing
import Voxel
import WorldModel
import XCTest

@MainActor final class UnavailableRayTests: XCTestCase {
    func testMissingColumnIsTypedAndExplicitStopStillRemainsBounded() async throws {
        var ray = BlockRay(origin: SIMD3(17.5, 5, -0.5), direction: SIMD3(0, -1, 0))
        for entities in [false, true] {
            do {
                if entities { _ = try await ray.target { _ in nil } } else { _ = try await ray.hit { _ in nil } }
                XCTFail("An unavailable column must not become an empty ray")
            } catch let error as BlockRay.UnavailableColumn {
                XCTAssertEqual(error.column, .init(x: 1, z: -1))
                XCTAssertEqual(error.localizedDescription, "The selected ray reaches an unavailable column")
            }
        }
        ray.stopsAtUnavailable = true
        let hit = try await ray.hit { _ in nil }
        XCTAssertNil(hit)
    }

    func testKnownEntityBeforeTheBoundaryRemainsPickableAndUnknownSpaceOccludesTheFartherEntity() async throws {
        let near = try entity(x: 10, uuid: 1)
        let far = try entity(x: 18, uuid: 2)
        let address = ColumnAddress(x: 0, z: 0)
        let source = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [near])
        var ray = BlockRay(origin: SIMD3(8, 1.5, 8), direction: SIMD3(1, 0, 0))
        ray.additionalEntities = [far]
        let target = try await ray.target { $0 == address ? source : nil }
        guard case .entity(let picked) = target else { return XCTFail("The known nearby entity must remain selectable") }
        XCTAssertEqual(picked, near)
        let empty = ChunkColumn(address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0)
        do {
            _ = try await ray.target { $0 == address ? empty : nil }
            XCTFail("The entity beyond the unavailable boundary must not be selected")
        } catch let error as BlockRay.UnavailableColumn {
            XCTAssertEqual(error.column, .init(x: 1, z: 0))
        }
    }

    func testBuildPlaneCannotTurnAnUnavailableColumnIntoAir() async throws {
        let bounds = BlockSelection(.init(x: 16, y: 0, z: 0), .init(x: 31, y: 1, z: 15))
        let ray = BlockRay(origin: SIMD3(17.5, 5, 0.5), direction: SIMD3(0, -1, 0))
        do {
            _ = try await ray.brushHit(placing: true, planeY: 0, inside: bounds) { _ in nil }
            XCTFail("The build plane must not invent an available column")
        } catch let error as BlockRay.UnavailableColumn {
            XCTAssertEqual(error.column, .init(x: 1, z: 0))
        }
    }

    func testKnownFluidBeforeTheBoundaryAndActualReadErrorsKeepTheirMeaning() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[10 + 8 * 16 + 1 * 256] = 1
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:water", properties: [:])], indices: indices)],
            sourceBytes: 0, fingerprint: 0)
        var ray = BlockRay(origin: SIMD3(8, 1.5, 8.5), direction: SIMD3(1, 0, 0))
        ray.includesFluids = true
        let target = try await ray.target { $0 == address ? column : nil }
        guard case .block(let hit) = target else { return XCTFail("The known fluid hit must remain selectable") }
        XCTAssertEqual(hit.position, .init(x: 10, y: 1, z: 8))
        for entities in [false, true] {
            do {
                if entities {
                    _ = try await ray.target { _ in throw WorldError.invalid("Corrupt NBT payload") }
                } else {
                    _ = try await ray.hit { _ in throw WorldError.invalid("Corrupt NBT payload") }
                }
                XCTFail("A corrupt column must remain an error")
            } catch WorldError.invalid(let detail) {
                XCTAssertEqual(detail, "Corrupt NBT payload")
            }
        }
    }

    private func entity(x: Double, uuid: Int32) throws -> WorldEntity {
        try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:pig"), "UUID": .ints([uuid, 2, 3, 4]),
                            "Pos": .list(type: 6, [.double(x), .double(1), .double(8)]),
                        ])
                    ])
            ).first)
    }
}
