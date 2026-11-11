import Assets
import XCTest

final class MaterialKindTests: XCTestCase {
    func testMaterialKindsKeepTheExistingGpuCodes() {
        XCTAssertEqual(MaterialKind.opaque.rawValue, UInt32(0))
        XCTAssertEqual(MaterialKind.cutout.rawValue, UInt32(1))
        XCTAssertEqual(MaterialKind.translucent.rawValue, UInt32(2))
        XCTAssertEqual(MaterialKind.cross.rawValue, UInt32(3))
        XCTAssertNil(MaterialKind(rawValue: 4))
    }
}
