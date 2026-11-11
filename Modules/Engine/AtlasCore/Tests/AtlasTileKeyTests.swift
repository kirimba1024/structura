import AtlasCore
import Foundation
import XCTest

final class AtlasTileKeyTests: XCTestCase {
    func testJSONAndPropertyListsRejectEveryInvalidKeyBeforeDerivedArithmetic() throws {
        let invalid = [
            "side": [0, 129, 257, Int.min, Int.max],
            "level": [-1, 17, Int.min, Int.max],
            "x": [-4_000_001, 4_000_000, Int.min, Int.max],
            "z": [-4_000_001, 4_000_000, Int.min, Int.max],
        ]
        for (field, values) in invalid {
            for value in values {
                var key = ["x": 0, "z": 0, "level": 2, "side": 256]
                key[field] = value
                let json = try JSONSerialization.data(withJSONObject: key)
                let plist = try PropertyListSerialization.data(fromPropertyList: key, format: .binary, options: 0)
                XCTAssertThrowsError(try JSONDecoder().decode(AtlasTileKey.self, from: json), "\(field): \(value)")
                XCTAssertThrowsError(try PropertyListDecoder().decode(AtlasTileKey.self, from: plist), "\(field): \(value)")
            }
        }
    }

    func testValidBoundaryKeysKeepTheirJSONAndPropertyListFormat() throws {
        for side in [128, 256] {
            for level in [0, 16] {
                for x in [-4_000_000, 3_999_999] {
                    for z in [-4_000_000, 3_999_999] {
                        let key = try AtlasTileKey(x: x, z: z, level: level, side: side)
                        let json = try JSONEncoder().encode(key)
                        let plist = try PropertyListEncoder().encode(key)
                        XCTAssertEqual(try JSONDecoder().decode(AtlasTileKey.self, from: json), key)
                        XCTAssertEqual(try PropertyListDecoder().decode(AtlasTileKey.self, from: plist), key)
                        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Int])
                        XCTAssertEqual(fields, ["x": x, "z": z, "level": level, "side": side])
                        XCTAssertEqual(key.span, side * (1 << level))
                    }
                }
            }
        }
    }
}
