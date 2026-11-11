import Foundation
import XCTest

@testable import Assets

final class AtlasMaterialFingerprintTests: XCTestCase {
    private func objects(identity: UInt8, color: UInt8 = 50, height: Float = 1) -> ObjectModels {
        let atlas = ObjectAtlas(width: 1, height: 1, pixels: [color, 100, 150, 255], tiles: ["chest": .init(origin: .zero, size: .init(1, 1))])
        let face = ObjectFace(texture: "chest", direction: "up", vertices: [[0, height, 0, 0, 0]], tint: nil)
        return ObjectModels(
            glyphs: [:], atlas: atlas, fingerprint: Data([identity]), version: "fixture", creatures: [:], models: [:],
            blocks: ["chest": ["": [face]]], bakedBlocks: [:], properties: [:])
    }

    func testObjectPresentationChangesKeepTerrainCacheWhileBlockGeometryAndPixelsInvalidateIt() {
        let original = MaterialLibrary(textures: [], layers: [:], objects: objects(identity: 1))
        let unrelated = MaterialLibrary(textures: [], layers: [:], objects: objects(identity: 2))
        XCTAssertNotEqual(original.fingerprint, unrelated.fingerprint)
        XCTAssertEqual(original.atlasFingerprint, unrelated.atlasFingerprint)
        XCTAssertNotEqual(original.atlasFingerprint, MaterialLibrary(textures: [], layers: [:], objects: objects(identity: 1, color: 70)).atlasFingerprint)
        XCTAssertNotEqual(original.atlasFingerprint, MaterialLibrary(textures: [], layers: [:], objects: objects(identity: 1, height: 2)).atlasFingerprint)
    }
}
