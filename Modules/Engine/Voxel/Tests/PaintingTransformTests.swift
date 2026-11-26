import Formats
import Voxel
import WorldModel
import XCTest

final class PaintingTransformTests: XCTestCase {
    private let sizes = [SIMD2(1, 1), .init(2, 1), .init(1, 2), .init(2, 2), .init(3, 3), .init(4, 4)]
    private let directions: [BlockDirection] = [.north, .south, .east, .west]
    private let transforms: [(BlockAxis, Bool)] = [(.x, true), (.y, true), (.z, true), (.y, false)]

    func testEveryWallAndPaintingParityKeepsItsCenterAndRoundTrips() throws {
        for blocks in sizes {
            for direction in directions {
                for (axis, mirror) in transforms {
                    let node = try painting(blocks: blocks, direction: direction, version: 3955)
                    let transform = BlockTransform(axis: axis, mirror: mirror)
                    let result = try transform.entity(node, size: SIMD3(repeating: 8), dataVersion: 3955)
                    let before = try EntityTree.position(node)
                    let expected: SIMD3<Double>
                    switch (axis, mirror) {
                    case (.x, true): expected = SIMD3(8 - before.x, before.y, before.z)
                    case (.y, true): expected = SIMD3(before.x, 8 - before.y, before.z)
                    case (.z, true): expected = SIMD3(before.x, before.y, 8 - before.z)
                    default: expected = SIMD3(8 - before.z, before.y, before.x)
                    }
                    let attachment = try XCTUnwrap(EntityAttachment.read(result, dataVersion: 3955))
                    XCTAssertEqual(try EntityTree.position(result), expected)
                    XCTAssertEqual(attachment.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16)), expected)
                    XCTAssertEqual(result["TileX"]?.tag, 3)
                    XCTAssertEqual(result["TileY"]?.tag, 2)
                    XCTAssertEqual(result["TileZ"]?.tag, 4)
                    XCTAssertEqual(result["Foreign"], node["Foreign"])
                    var restored = result
                    for _ in 1..<(mirror ? 2 : 4) { restored = try transform.entity(restored, size: SIMD3(repeating: 8), dataVersion: 3955) }
                    XCTAssertEqual(restored, node)
                }
            }
        }
    }

    func testModernBlockPositionUsesTheSameCorrectionAndKeepsInactiveFields() throws {
        for blocks in sizes.prefix(4) {
            for direction in directions {
                for (axis, mirror) in transforms {
                    let node = try painting(blocks: blocks, direction: direction, version: 4325)
                    let result = try BlockTransform(axis: axis, mirror: mirror).entity(node, size: SIMD3(repeating: 8), dataVersion: 4325)
                    let attachment = try XCTUnwrap(EntityAttachment.read(result, dataVersion: 4325))
                    XCTAssertEqual(
                        attachment.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16)), try EntityTree.position(result, dataVersion: 4325))
                    XCTAssertEqual(result["block_pos"]?.tag, 11)
                    XCTAssertEqual(result["TileX"], .string("foreign"))
                }
            }
        }
    }

    func testUnresolvedVariantUsesExactStoredParityAndAmbiguousDataRefuses() throws {
        let node = try painting(blocks: SIMD2(2, 2), direction: .north, version: 3955)
        XCTAssertNoThrow(try BlockTransform(axis: .x, mirror: true).entity(node, size: SIMD3(repeating: 8), dataVersion: 3955))
        guard case .compound(var fields) = node else { return XCTFail("Expected a painting") }
        fields["Pos"] = .list(type: 6, [.double(3.25), .double(4), .double(3.96875)])
        let invalid = NBT.compound(fields)
        XCTAssertThrowsError(try BlockTransform(axis: .x, mirror: true).entity(invalid, size: SIMD3(repeating: 8), dataVersion: 3955)) {
            XCTAssertTrue($0.localizedDescription.contains("native half-block center"))
        }
        fields["TileX"] = nil
        fields["TileY"] = nil
        fields["TileZ"] = nil
        XCTAssertThrowsError(try BlockTransform(axis: .x, mirror: true).entity(.compound(fields), size: SIMD3(repeating: 8), dataVersion: 3955))
        XCTAssertEqual(invalid["Foreign"], node["Foreign"])
    }

    func testReflectionThatSwapsPaintingUpWithASideAxisRefuses() throws {
        let node = try painting(blocks: SIMD2(2, 1), direction: .south, version: 3955)
        let orientation = GridOrientation.identity.mirrored(around: .x).rotated(around: .z, quarters: 1)
        XCTAssertThrowsError(try BlockTransform(orientation: orientation).entity(node, size: SIMD3(repeating: 8), dataVersion: 3955))
    }

    private func painting(blocks: SIMD2<Int>, direction: BlockDirection, version: Int) throws -> NBT {
        var fields = NBTCompound([
            "id": .string("minecraft:painting"), "variant": .string("example:unresolved"), "facing": .string(direction.rawValue),
            "UUID": .ints([1, 2, 3, 4]), "Foreign": .long(9_007_199_254_740_993), "Empty": .list(type: 4, []),
        ])
        if version >= 4325 {
            fields["block_pos"] = .ints([3, 3, 3])
            fields["TileX"] = .string("foreign")
        } else {
            fields["TileX"] = .int(3)
            fields["TileY"] = .short(3)
            fields["TileZ"] = .long(3)
        }
        let attachment = try XCTUnwrap(EntityAttachment.read(.compound(fields), dataVersion: version))
        let center = attachment.position(fallback: .zero, pixels: SIMD2(blocks.x * 16, blocks.y * 16))
        fields["Pos"] = .list(type: 6, [.double(center.x), .double(center.y), .double(center.z)])
        fields["Rotation"] = .list(type: 5, [.float(Float(attachment.angles.x)), .float(Float(attachment.angles.y))])
        return .compound(fields)
    }
}
