import Assets
import Foundation
import Meshing
import Synchronization
import Voxel
import WorldModel
import XCTest

final class EntityRaycastTests: XCTestCase {
    func testRenderedLongTextIsSelectableAcrossItsFullWidth() async throws {
        let material = materials()
        let component = String(data: try JSONSerialization.data(withJSONObject: ["text": String(repeating: "W", count: 100)]), encoding: .utf8)!
        let text = try entity("text_display", fields: ["text": .string(component), "line_width": .int(10000), "background": .int(0)])
        let shape = try XCTUnwrap(EntityShape.build(text, materials: material))
        XCTAssertGreaterThan(shape.upper.x - shape.lower.x, 14)
        for x in [-6.5, 0.5, 7.5] {
            var ray = BlockRay(origin: SIMD3(x, 0.1, -4), direction: SIMD3(0, 0, 1))
            ray.entityShape = { try EntityShape.build($0, materials: material) }
            XCTAssertNotNil(shape.intersection(origin: ray.origin, direction: ray.direction))
            let target = try await ray.target { address in
                ChunkColumn(
                    address: address, dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0,
                    entities: address == ColumnAddress(x: 0, z: 0) ? [text] : [])
            }
            guard case .entity(let selected) = target else {
                XCTFail("Missed visible text at x=\(x)")
                continue
            }
            XCTAssertEqual(selected, text)
        }
    }

    func testExactBoundsHaveNoGuessedExtentLimitAndEmptySpaceInsideTheBoundsDoesNotSelect() async throws {
        let value = try entity("example", fields: [:])
        let shape = EntityShape(
            origin: .zero, lower: SIMD3(-80, 0, 0), upper: SIMD3(80, 1, 1),
            faces: [
                [SIMD3(-80, 0, 0.5), SIMD3(-79, 0, 0.5), SIMD3(-79, 1, 0.5), SIMD3(-80, 1, 0.5)],
                [SIMD3(79, 0, 0.5), SIMD3(80, 0, 0.5), SIMD3(80, 1, 0.5), SIMD3(79, 1, 0.5)],
            ], lines: [])
        for (x, hit) in [(-79.5, true), (0.5, false), (79.5, true), (81, false)] {
            let ray = BlockRay(origin: SIMD3(x, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
            let selected = try await ray.entityIntersection(in: [value], limit: 10)
            XCTAssertEqual(selected != nil, hit)
        }
    }

    func testOcclusionVisibilityFallbackAndCancellationArePreserved() async throws {
        let value = try entity("pig", fields: [:])
        let calls = Mutex(0)
        var ray = BlockRay(
            origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1),
            entityShape: { _ in
                calls.withLock { $0 += 1 }
                return nil
            })
        let occluded = try await ray.entityIntersection(in: [value], limit: 1)
        XCTAssertNil(occluded)
        let fallback = try await ray.entityIntersection(in: [value], limit: 10)
        XCTAssertEqual(fallback?.entity, value)
        ray.entityVisible = { _ in false }
        let before = calls.withLock { $0 }
        let hidden = try await ray.entityIntersection(in: [value], limit: 10)
        XCTAssertNil(hidden)
        XCTAssertEqual(calls.withLock { $0 }, before)
        ray.entityVisible = nil
        ray.entityShape = { _ in throw CancellationError() }
        do {
            _ = try await ray.entityIntersection(in: [value], limit: 10)
            XCTFail("Cancellation was swallowed")
        } catch is CancellationError {}
    }

    func testCoincidentEntitiesHaveTheSameTargetInEitherCandidateOrder() async throws {
        let a = try entity("pig", fields: ["UUID": .ints([0, 0, 0, 1])])
        let b = try entity("pig", fields: ["UUID": .ints([0, 0, 0, 2])])
        let ray = BlockRay(origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1))
        let first = try await ray.entityIntersection(in: [a, b], limit: 10)
        let second = try await ray.entityIntersection(in: [b, a], limit: 10)
        XCTAssertEqual(first?.entity, a)
        XCTAssertEqual(second?.entity, a)
    }

    func testSmallNonzeroDirectionIsNotTreatedAsParallelToTheBounds() async throws {
        let value = try entity("pig", fields: [:])
        let face: [SIMD3<Float>] = [SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(1, 1, 0), SIMD3(0, 1, 0)]
        let shape = EntityShape(origin: .zero, lower: .zero, upper: SIMD3(1, 1, 0), faces: [face], lines: [])
        let ray = BlockRay(origin: SIMD3(-5e-14, 0.5, -1), direction: SIMD3(1e-13, 0, 1), entityShape: { _ in shape })
        let selected = try await ray.entityIntersection(in: [value], limit: 2)
        XCTAssertEqual(selected?.entity, value)
    }

    func testKnownEntityBeforeUnfinishedTerrainRemainsSelectableAfterNeighborReads() async throws {
        let value = try entity("example", fields: [:])
        let owner = ColumnAddress(x: 0, z: 0)
        let shape = Self.surface(at: 4)
        let far = ColumnAddress(x: 0, z: 2)
        let side = ColumnAddress(x: 1, z: 0)
        for unfinished in [far, side] {
            var ray = BlockRay(origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
            ray.maximumDistance = 64
            let read: @Sendable (ColumnAddress) async throws -> ChunkColumn? = { address in
                if address == unfinished { throw WorldError.notGenerated }
                return Self.column(address, entities: address == owner ? [value] : [])
            }
            let target = try await ray.target(read: read)
            guard case .entity(let selected) = target else {
                XCTFail("Unfinished column \(unfinished) hid a known entity")
                continue
            }
            XCTAssertEqual(selected, value)
            if unfinished == far {
                do {
                    _ = try await ray.hit(read: read)
                    XCTFail("Block-only inspection must preserve the unfinished-terrain refusal")
                } catch WorldError.notGenerated {}
            }
        }
    }

    func testUnfinishedTerrainStillThrowsForMissingEntitiesEmptyBoundsAndHitsBeyondItsBoundary() async throws {
        let value = try entity("example", fields: [:])
        let owner = ColumnAddress(x: 0, z: 0)
        let hollow = EntityShape(
            origin: .zero, lower: SIMD3(-1, 0, 4), upper: SIMD3(2, 1, 4),
            faces: [
                [SIMD3(-1, 0, 4), SIMD3(-0.5, 0, 4), SIMD3(-0.5, 1, 4), SIMD3(-1, 1, 4)],
                [SIMD3(1.5, 0, 4), SIMD3(2, 0, 4), SIMD3(2, 1, 4), SIMD3(1.5, 1, 4)],
            ], lines: [])
        let cases: [(ColumnAddress, [WorldEntity], EntityShape)] = [
            (.init(x: 0, z: 2), [], Self.surface(at: 4)), (.init(x: 1, z: 0), [], Self.surface(at: 4)),
            (.init(x: 0, z: 2), [value], hollow), (.init(x: 1, z: 0), [value], hollow),
            (.init(x: 0, z: 1), [value], Self.surface(at: 40)), (.init(x: 0, z: 1), [value], Self.surface(at: 16)),
            (.init(x: 0, z: -1), [value], Self.surface(at: 4)),
        ]
        for (unfinished, entities, shape) in cases {
            var ray = BlockRay(origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
            ray.maximumDistance = 64
            do {
                _ = try await ray.target { address in
                    if address == unfinished { throw WorldError.notGenerated }
                    return Self.column(address, entities: address == owner ? entities : [])
                }
                XCTFail("Unfinished terrain became a valid miss at \(unfinished)")
            } catch WorldError.notGenerated {}
        }
    }

    func testStoneStillOccludesAnEntityWhenUnfinishedTerrainIsFartherAway() async throws {
        let value = try entity("example", fields: [:])
        let owner = ColumnAddress(x: 0, z: 0)
        let shape = Self.surface(at: 4)
        let stone = BlockPosition(x: 0, y: 0, z: 2)
        let unfinished = ColumnAddress(x: 0, z: 2)
        var ray = BlockRay(origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
        ray.maximumDistance = 64
        let target = try await ray.target { address in
            if address == unfinished { throw WorldError.notGenerated }
            return Self.column(address, entities: address == owner ? [value] : [], stone: address == owner ? stone : nil)
        }
        guard case .block(let hit) = target else { return XCTFail("The stone in front must occlude the entity") }
        XCTAssertEqual(hit.position, stone)
    }

    func testCorruptionAndCancellationBehindAKnownEntityStillPropagate() async throws {
        let value = try entity("example", fields: [:])
        let owner = ColumnAddress(x: 0, z: 0)
        let shape = Self.surface(at: 4)
        for cancelled in [false, true] {
            var ray = BlockRay(origin: SIMD3(0.5, 0.5, -4), direction: SIMD3(0, 0, 1), entityShape: { _ in shape })
            ray.maximumDistance = 64
            do {
                _ = try await ray.target { address in
                    if address == ColumnAddress(x: 0, z: 2) {
                        if cancelled { throw CancellationError() }
                        throw WorldError.invalid("Damaged chunk data")
                    }
                    return Self.column(address, entities: address == owner ? [value] : [])
                }
                XCTFail("The read failure was hidden by an entity")
            } catch is CancellationError { XCTAssertTrue(cancelled) } catch WorldError.invalid(let message) {
                XCTAssertFalse(cancelled)
                XCTAssertEqual(message, "Damaged chunk data")
            }
        }
    }

    private static func surface(at z: Float) -> EntityShape {
        EntityShape(
            origin: .zero, lower: SIMD3(0, 0, Double(z)), upper: SIMD3(1, 1, Double(z)),
            faces: [
                [SIMD3(0, 0, z), SIMD3(1, 0, z), SIMD3(1, 1, z), SIMD3(0, 1, z)]
            ], lines: [])
    }

    private static func column(_ address: ColumnAddress, entities: [WorldEntity], stone: BlockPosition? = nil) -> ChunkColumn {
        var sections: [Int: SectionPage] = [:]
        if let stone {
            var indices = [UInt16](repeating: 0, count: 4096)
            indices[stone.index] = 1
            sections[stone.section] = SectionPage(y: stone.section, palette: [.air, BlockState(name: "minecraft:stone", properties: [:])], indices: indices)
        }
        return ChunkColumn(address: address, dataVersion: 3955, sections: sections, sourceBytes: 0, fingerprint: 0, entities: entities)
    }

    private func entity(_ name: String, fields: [String: NBT]) throws -> WorldEntity {
        let root: NBT = .compound(
            fields.merging(["id": .string("minecraft:" + name), "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)])]) { _, standard in standard })
        return try XCTUnwrap(WorldEntity.read(.list(type: 10, [root])).first)
    }

    private func materials() -> MaterialLibrary {
        let glyph = BitmapGlyph(texture: "font/ascii", origin: .zero, pixels: SIMD2(1, 1), width: 6, height: 8, ascent: 7, advance: 6)
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [255, 255, 255, 255], tiles: ["font/ascii": .init(origin: .zero, size: SIMD2(1, 1))])
        let models = ObjectModels(
            glyphs: [87: glyph], atlas: atlas, fingerprint: Data(), version: "1.21.1", creatures: [:], models: [:], blocks: [:], bakedBlocks: [:],
            properties: [:])
        return MaterialLibrary(textures: [], layers: [:], objects: models)
    }
}
