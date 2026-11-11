import Assets
import Formats
import Foundation
import TestSupport
import WorldModel
import XCTest

@testable import Meshing

final class BlockItemCatalogTests: XCTestCase {
    func testBlockGeometryUsesTheMaterialCatalogDefaultsAndPreservesExplicitProperties() throws {
        let source = try TestResources.java1211Materials()
        let library = try XCTUnwrap(source.objects)
        let original = try source.blockCatalog.get()
        let name = "minecraft:oak_stairs"
        let definition = try XCTUnwrap(original.blocks[name])
        var defaults = definition.defaults
        defaults["facing"] = "east"
        let catalog = BlockCatalog(
            version: original.version, dataVersion: original.dataVersion,
            blocks: [name: .init(defaults: defaults, properties: definition.properties)])
        let changed = materials(source, catalog: .success(catalog))
        let items = EntityItems(library: library, materials: changed)
        let expected = EntityItems(library: library, materials: source)
        let implicit = try XCTUnwrap(items.block(BlockState(name: name, properties: [:])))
        let east = try XCTUnwrap(expected.block(BlockCatalog.resolve("oak_stairs[facing=east]")))
        let north = try XCTUnwrap(expected.block(BlockCatalog.resolve("oak_stairs[facing=north]")))
        XCTAssertFalse(implicit.isEmpty)
        XCTAssertEqual(bytes(implicit), bytes(east))
        XCTAssertNotEqual(bytes(implicit), bytes(north))
        XCTAssertEqual(bytes(try XCTUnwrap(items.block(BlockState(name: name, properties: ["facing": "north"])))), bytes(north))
        XCTAssertNotEqual(changed.fingerprint, source.fingerprint)
    }

    func testCatalogFailureCannotProduceBlockOrItemGeometryFromEmptyDefaults() throws {
        let source = try TestResources.java1211Materials()
        let library = try XCTUnwrap(source.objects)
        let failed = materials(source, catalog: .failure(WorldError.invalid("Catalog read refused")))
        let items = EntityItems(library: library, materials: failed)
        for name in ["minecraft:stone", "minecraft:oak_stairs", "minecraft:red_bed", "minecraft:lantern"] {
            XCTAssertNil(items.block(BlockState(name: name, properties: [:]), blockEntity: false), name)
            XCTAssertNil(items.block(BlockState(name: name, properties: [:]), blockEntity: true), name)
            XCTAssertNil(items.stack(.compound(["id": .string(name)])), name)
        }
        XCTAssertNil(items.stack(.compound(["id": .string("minecraft:apple")])))
        XCTAssertTrue(failed.resourceIssues.contains { $0.contains("Catalog read refused") })
        XCTAssertFalse(try XCTUnwrap(EntityItems(library: library, materials: source).stack(.compound(["id": .string("minecraft:apple")]))).isEmpty)
    }

    private func materials(_ source: MaterialLibrary, catalog: Result<BlockCatalog, Error>) -> MaterialLibrary {
        MaterialLibrary(
            textures: source.textures, layers: source.layers, models: source.models, objects: source.objects, animations: source.animations,
            biomes: source.biomes, guide: source.guide, atmosphere: source.atmosphere, sourceArchives: source.sourceArchives, portals: source.portals,
            creativeCatalog: source.creativeCatalog, surfaceRules: source.surfaceRules, blockCatalog: catalog)
    }

    private func bytes<T>(_ values: [T]) -> Data { values.withUnsafeBytes { Data($0) } }
}
