import Assets
import Meshing
import TestSupport
import WorldModel
import XCTest

final class FoxAppearanceTests: XCTestCase {
    func testSavedSleepingFlagChoosesExactNativeTextureForBothVariantsAndAges() throws {
        let models = try XCTUnwrap(TestResources.java1211Materials().objects)
        let cases: [(String?, NBT?, String)] = [
            (nil, nil, "fox"), ("red", .byte(0), "fox"), ("red", .byte(1), "fox_sleep"),
            ("snow", nil, "snow_fox"), ("snow", .byte(0), "snow_fox"), ("snow", .byte(1), "snow_fox_sleep"),
        ]
        for (type, sleeping, expected) in cases {
            for age in [0, -24000] {
                for posture in ["", "Sitting", "Crouching"] {
                    var fields: [String: NBT] = [
                        "id": .string("minecraft:fox"), "UUID": .ints([1, 2, 3, 4]), "Age": .int(Int32(age)),
                        "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                        "test:typed": .compound(["long": .long(9_007_199_254_740_993), "empty": .list(type: 4, [])]),
                    ]
                    fields["Type"] = type.map(NBT.string)
                    fields["Sleeping"] = sleeping
                    if !posture.isEmpty { fields[posture] = .byte(1) }
                    let data = NBT.compound(fields)
                    let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
                    let appearance = try XCTUnwrap(EntityAppearance(entity, models: models))
                    XCTAssertEqual(appearance.texture, "entity/fox/" + expected)
                    XCTAssertNotNil(models.atlas.tiles[appearance.texture])
                    XCTAssertEqual(appearance.baby, age < 0)
                    XCTAssertEqual(entity.data, data)
                }
            }
        }
    }
}
