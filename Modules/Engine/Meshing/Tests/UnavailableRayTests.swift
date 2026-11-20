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
        for state in [
            BlockState(name: "minecraft:water", properties: [:]), .init(name: "minecraft:lava", properties: [:]),
            .init(name: "minecraft:bubble_column", properties: ["drag": "false"]), .init(name: "minecraft:bubble_column", properties: ["drag": "true"]),
        ] {
            let column = ChunkColumn(
                address: address, dataVersion: 3955, sections: [0: SectionPage(y: 0, palette: [.air, state], indices: indices)],
                sourceBytes: 0, fingerprint: 0)
            for includesFluids in [false, true] {
                var ray = BlockRay(origin: SIMD3(8, 1.5, 8.5), direction: SIMD3(1, 0, 0))
                ray.includesFluids = includesFluids
                let target = try await ray.target { $0 == address ? column : nil }
                guard case .block(let hit) = target else { return XCTFail("The known fluid hit must remain selectable") }
                XCTAssertEqual(hit.position, .init(x: 10, y: 1, z: 8))
            }
        }
        let ray = BlockRay(origin: SIMD3(8, 1.5, 8.5), direction: SIMD3(1, 0, 0))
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

    func testAnEntityBehindABubbleColumnRemainsSelectableUntilFluidPickingIsEnabled() async throws {
        let address = ColumnAddress(x: 0, z: 0)
        let pig = try entity(x: 12, uuid: 1)
        var indices = [UInt16](repeating: 0, count: 4096)
        indices[10 + 8 * 16 + 1 * 256] = 1
        let column = ChunkColumn(
            address: address, dataVersion: 3955,
            sections: [0: SectionPage(y: 0, palette: [.air, .init(name: "minecraft:bubble_column", properties: ["drag": "false"])], indices: indices)],
            sourceBytes: 0, fingerprint: 0, entities: [pig])
        var ray = BlockRay(origin: SIMD3(8, 1.5, 8), direction: SIMD3(1, 0, 0))
        let ordinary = try await ray.target { $0 == address ? column : nil }
        guard case .entity(let picked) = ordinary else { return XCTFail("The entity behind the water must remain selectable") }
        XCTAssertEqual(picked, pig)
        ray.includesFluids = true
        let target = try await ray.target { $0 == address ? column : nil }
        guard case .block(let hit) = target else { return XCTFail("The known fluid hit must remain selectable") }
        XCTAssertEqual(hit.position, .init(x: 10, y: 1, z: 8))
    }

    func testWaterPlantsAndWaterloggedBlocksKeepTheirOwnTargetsAndLayerVisibility() async throws {
        let point = BlockPosition(x: 2, y: 2, z: 2)
        for state in [
            BlockState(name: "minecraft:kelp", properties: [:]), .init(name: "minecraft:seagrass", properties: [:]),
            .init(name: "minecraft:oak_slab", properties: ["waterlogged": "true"]),
        ] {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[point.index] = 1
            indices[point.index - 256] = 2
            let column = ChunkColumn(
                address: point.column, dataVersion: 3955,
                sections: [0: SectionPage(y: 0, palette: [.air, state, .init(name: "minecraft:stone", properties: [:])], indices: indices)],
                sourceBytes: 0, fingerprint: 0)
            var ray = BlockRay(origin: SIMD3(2.5, 6, 2.5), direction: SIMD3(0, -1, 0))
            for includesFluids in [false, true] {
                ray.includesFluids = includesFluids
                let hit = try await ray.hit { _ in column }
                XCTAssertEqual(hit?.position, point)
            }
            ray.visible = { $0 != point }
            let hidden = try await ray.hit { _ in column }
            XCTAssertEqual(hidden?.position, .init(x: 2, y: 1, z: 2))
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
