import Formats
import Voxel
import WorldModel
import XCTest

final class GridTransformTests: XCTestCase {
    func testFourTurnsAndTwoMirrorsRestoreExactCoordinatesAtCenterAndEdges() throws {
        let selection = BlockSelection(.init(x: -5, y: -2, z: 7), .init(x: -4, y: 0, z: 10))
        let center = selection.lower.vector + GridOrientation.identity.pivot(size: selection.dimensions)
        for axis in BlockAxis.allCases {
            let turn = GridOrientation.identity.rotated(around: axis, quarters: 1)
            for pivot in [center, selection.lower.vector, selection.upper.vector + 1] {
                var transform = GridTransform.identity
                for _ in 0..<4 { transform = try transform.applying(turn, around: pivot) }
                XCTAssertEqual(transform, .identity)
                XCTAssertEqual(transform.origin(of: selection), selection.lower)
            }
            let mirror = GridOrientation.identity.mirrored(around: axis)
            let geometricCenter = selection.lower.vector + SIMD3<Double>(selection.dimensions) / 2
            let reflected = try GridTransform.identity.applying(mirror, around: geometricCenter)
            XCTAssertEqual(reflected.origin(of: selection), selection.lower)
            XCTAssertEqual(try reflected.applying(mirror, around: geometricCenter), .identity)
        }
        XCTAssertThrowsError(
            try GridTransform.identity.applying(
                .identity.rotated(around: .x, quarters: 1), around: selection.lower.vector + SIMD3<Double>(selection.dimensions) / 2))
    }

    func testNetOrientationTransformsRepresentableMetadataWithoutIntermediateLoss() throws {
        let catalog = try BlockCatalog.shared.get()
        let allowed = catalog.blocks.mapValues { $0.properties.mapValues(Set.init) }
        let stairs = try catalog.state("minecraft:oak_stairs")
        let inverted = try BlockTransform(orientation: .identity.rotated(around: .x, quarters: 2), allowLoss: true).state(
            stairs, allowed: allowed[stairs.name]!)
        XCTAssertNotEqual(inverted, stairs)
        XCTAssertNotEqual(inverted.properties["half"], stairs.properties["half"])
        let typed = NBT.long(9_007_199_254_740_993)
        let original = BlockClipboard(
            dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [stairs], indices: [0, 0],
            objects: [
                BlockEntity(position: .zero, data: .compound(["id": .string("minecraft:chest"), "Custom": typed]))
            ])
        var orientation = GridOrientation.identity
        for _ in 0..<4 { orientation = orientation.rotated(around: .x, quarters: 1) }
        let restored = try original.transformed(BlockTransform(orientation: orientation, allowLoss: true), allowed: allowed)
        XCTAssertEqual(restored.palette, original.palette)
        XCTAssertEqual(restored.indices, original.indices)
        XCTAssertEqual(restored.objects, original.objects)
    }

    func testMixedTransformsComposeInOrderAndInverseReturnsToOriginal() throws {
        let x = GridOrientation.identity.rotated(around: .x, quarters: 1)
        let mirror = GridOrientation.identity.mirrored(around: .z)
        let orientation = mirror.composed(with: x)
        XCTAssertTrue(orientation.reflected)
        XCTAssertNotEqual(orientation, x.composed(with: mirror))
        XCTAssertEqual(orientation.inverse.composed(with: orientation), .identity)
        let p = SIMD3<Int>(2, -3, 4)
        XCTAssertEqual(orientation.vector(p), mirror.vector(x.vector(p)))
        let pivot = SIMD3<Double>(-3, 1, 8)
        let transform = try GridTransform.identity.applying(orientation, around: pivot).moved(by: SIMD3(4, 2, -7))
        let reversed = try transform.moved(by: SIMD3(-4, -2, 7)).applying(orientation.inverse, around: pivot)
        XCTAssertEqual(reversed, .identity)
    }
}
