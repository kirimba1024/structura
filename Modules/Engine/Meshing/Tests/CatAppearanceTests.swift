import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class CatAppearanceTests: XCTestCase {
    func testMissingVariantUsesNativeBlackTextureAndStoredVariantsKeepPriority() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let cases: [(NBT?, NBT?, String)] = [
            (nil, nil, "black"),
            (nil, .int(0), "tabby"),
            (nil, .int(10), "all_black"),
            (.string("minecraft:jellie"), .int(0), "jellie"),
            (.string("minecraft:tabby"), nil, "tabby"),
        ]
        let versions: [Int?] = [3700, 3837, 3955, nil]
        for version in versions {
            for (variant, legacyType, expected) in cases {
                var fields: [String: NBT] = [
                    "id": .string("minecraft:cat"), "UUID": .ints([1, 2, 3, 4]),
                    "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
                    "test:long": .long(9_007_199_254_740_993),
                ]
                fields["variant"] = variant
                fields["CatType"] = legacyType
                let data = NBT.compound(fields)
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data]), dataVersion: version).first)
                let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
                XCTAssertEqual(appearance.texture, "entity/cat/" + expected)
                XCTAssertNotNil(models.atlas.tiles[appearance.texture])
                XCTAssertEqual(entity.data, data)
            }
        }
    }
}
