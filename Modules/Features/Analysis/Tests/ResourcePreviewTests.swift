import Analysis
import Assets
import Document
import Formats
import Foundation
import Meshing
import TestSupport
import WorldModel
import XCTest

final class ResourcePreviewTests: XCTestCase {
    func testPrototypeAndGeometryUseTheSuppliedDefaultsAndValidationCatalog() throws {
        let source = try TestResources.java1211Materials()
        let catalog = BlockCatalog(
            version: "preview-test", dataVersion: 3955,
            blocks: ["minecraft:redstone_lamp": .init(defaults: ["lit": "true"], properties: ["lit": ["true"]])])
        let materials = MaterialLibrary(
            textures: source.textures, layers: source.layers, models: source.models, objects: source.objects,
            animations: source.animations, biomes: source.biomes, guide: source.guide, creativeCatalog: source.creativeCatalog,
            surfaceRules: source.surfaceRules, blockCatalog: .success(catalog))
        let value = try ResourcePreview.prototype("minecraft:redstone_lamp", kind: .block, materials: materials, dataVersion: 3700)
        XCTAssertEqual(value.dataVersion, 3700)
        XCTAssertEqual(value.state(.zero)?.properties, ["lit": "true"])
        let expected = try SurfaceMesh.build(value, materials: materials)
        let actual = try XCTUnwrap(ResourcePreview.mesh("minecraft:redstone_lamp", kind: "block", materials: materials, dataVersion: 3700))
        let item = try XCTUnwrap(ResourcePreview.mesh("minecraft:redstone_lamp", kind: "item", materials: materials, dataVersion: 3700))
        let pixels = try OrthographicRaster.thumbnail(expected, materials: materials, side: 64, yaw: 0.64, fit: true)
        for mesh in [actual, item] {
            XCTAssertEqual(try OrthographicRaster.thumbnail(mesh, materials: materials, side: 64, yaw: 0.64, fit: true).pixels, pixels.pixels)
        }
        let ordinary = try XCTUnwrap(ResourcePreview.catalog("minecraft:redstone_lamp", kind: "block", materials: source, dataVersion: 3700, models: true))
        XCTAssertNotEqual(ordinary.pixels, pixels.pixels)
    }

    func testCatalogFailureKeepsItsReasonInsteadOfUsingTheGlobalCatalog() throws {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Preview catalog refused")))
        for kind in ["block", "item"] {
            XCTAssertThrowsError(try ResourcePreview.mesh("minecraft:stone", kind: kind, materials: materials, dataVersion: 3955)) {
                XCTAssertTrue($0.localizedDescription.contains("Preview catalog refused"))
            }
        }
        XCTAssertThrowsError(try ResourcePreview.image("minecraft:stone", materials: materials)) {
            XCTAssertTrue($0.localizedDescription.contains("Preview catalog refused"))
        }
        XCTAssertThrowsError(try ResourcePreview.frames("minecraft:stone", kind: "block", materials: materials, dataVersion: 3955, count: 1, side: 64)) {
            XCTAssertTrue($0.localizedDescription.contains("Preview catalog refused"))
        }
    }

    func testEntityPrototypePreservesTheExplicitVersionWithoutReadingAnUnusedBlockCatalog() throws {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Unused block catalog")))
        let value = try ResourcePreview.prototype("minecraft:cow", kind: .entity, materials: materials, dataVersion: 3700)
        XCTAssertEqual(value.dataVersion, 3700)
        XCTAssertEqual(value.entities?.first?["id"], .string("minecraft:cow"))
    }

    func testFrameCancellationPrecedesPrototypePreparation() throws {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Not consumed")))
        XCTAssertThrowsError(
            try ResourcePreview.frames("minecraft:stone", kind: "block", materials: materials, dataVersion: 3955, count: 72, side: 64) {
                throw CancellationError()
            }
        ) { XCTAssertTrue($0 is CancellationError) }
    }
}
