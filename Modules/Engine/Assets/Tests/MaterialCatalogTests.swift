import Assets
import Formats
import WorldModel
import XCTest

final class MaterialCatalogTests: XCTestCase {
    func testUnavailableCatalogKeepsItsCauseInResourceIssuesAndCannotReuseKnownMaterials() throws {
        let valid = MaterialLibrary(textures: [], layers: [:])
        let failed = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Unreadable bundled block catalog")))
        XCTAssertEqual(failed.resourceIssues, ["Block catalog: Unreadable bundled block catalog"])
        XCTAssertThrowsError(try failed.blockCatalog.get()) { error in XCTAssertTrue(error.localizedDescription.contains("Unreadable bundled block catalog")) }
        XCTAssertEqual(try valid.blockCatalog.get().fingerprint, try BlockCatalog.shared.get().fingerprint)
        XCTAssertNotEqual(failed.fingerprint, valid.fingerprint)
        XCTAssertNotEqual(failed.atlasFingerprint, valid.atlasFingerprint)
    }

    func testChangedDefaultsHaveDifferentMaterialAndAtlasKeys() {
        func materials(_ lit: String) -> MaterialLibrary {
            let catalog = BlockCatalog(
                version: "test", dataVersion: 3955,
                blocks: ["minecraft:lamp": .init(defaults: ["lit": lit], properties: ["lit": ["false", "true"]])])
            return MaterialLibrary(textures: [], layers: [:], blockCatalog: .success(catalog))
        }
        let first = materials("false")
        let same = materials("false")
        let changed = materials("true")
        XCTAssertEqual(first.fingerprint, same.fingerprint)
        XCTAssertEqual(first.atlasFingerprint, same.atlasFingerprint)
        XCTAssertNotEqual(first.fingerprint, changed.fingerprint)
        XCTAssertNotEqual(first.atlasFingerprint, changed.atlasFingerprint)
        XCTAssertTrue(first.resourceIssues.isEmpty)
    }
}
