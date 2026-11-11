import Document
import Formats
import Foundation
import WorldModel
import XCTest

final class IndividualTemplateCatalogTests: XCTestCase {
    func testBlockCreationAndValidationPreserveTheCatalogFailure() throws {
        let failure: Result<BlockCatalog, Error> = .failure(WorldError.invalid("Individual catalog refused"))
        for identifier in ["minecraft:stone", "mod:custom_block[mode=foreign]"] {
            XCTAssertThrowsError(try IndividualTemplate.create(kind: .block, identifier: identifier, dataVersion: 3955, catalog: failure)) { error in
                XCTAssertTrue(error.localizedDescription.contains("Individual catalog refused"))
            }
            let template = try IndividualTemplate.create(kind: .block, identifier: identifier, dataVersion: 3955)
            XCTAssertThrowsError(try template.clipboard(catalog: failure)) { error in
                XCTAssertTrue(error.localizedDescription.contains("Individual catalog refused"))
            }
        }
    }

    func testPreparedDefaultsAndExplicitPropertiesUseTheSameCatalogForCreationAndValidation() throws {
        let original = try BlockCatalog.shared.get()
        var blocks = original.blocks
        let lamp = try XCTUnwrap(blocks["minecraft:redstone_lamp"])
        blocks["minecraft:redstone_lamp"] = .init(defaults: ["lit": "true"], properties: lamp.properties)
        let catalog = BlockCatalog(version: original.version, dataVersion: original.dataVersion, blocks: blocks)
        let template = try IndividualTemplate.create(kind: .block, identifier: "redstone_lamp", dataVersion: 3955, catalog: .success(catalog))
        XCTAssertEqual(template.state.properties["lit"], "true")
        XCTAssertEqual(try template.clipboard(catalog: .success(catalog)).state(.zero), template.state)
        XCTAssertEqual(
            try IndividualTemplate.create(kind: .block, identifier: "redstone_lamp[lit=false]", dataVersion: 3955, catalog: .success(catalog))
                .state.properties["lit"], "false")
        blocks["minecraft:redstone_lamp"] = .init(defaults: ["lit": "false"], properties: ["lit": ["false"]])
        let restricted = BlockCatalog(version: "test", dataVersion: 3955, blocks: blocks)
        XCTAssertThrowsError(try template.clipboard(catalog: .success(restricted)))
        XCTAssertThrowsError(try IndividualTemplate.create(kind: .block, identifier: "redstone_lamp[lit=unknown]", dataVersion: 3955)) { error in
            XCTAssertTrue(error.localizedDescription.contains("lit=unknown"))
        }
    }

    func testUnknownCustomBlockKeepsItsPropertiesAndTypedData() throws {
        var template = try IndividualTemplate.create(kind: .block, identifier: "mod:panel[mode=foreign]", dataVersion: 3955)
        let root: NBT = .compound(["id": .string("mod:panel"), "Foreign": .long(99), "Empty": .list(type: 8, [])])
        template.baseline = root
        template.text = try SNBT.encode(root)
        let value = try template.clipboard()
        XCTAssertEqual(value.state(.zero)?.properties, ["mode": "foreign"])
        XCTAssertEqual(value.objects.first?.data["Foreign"], .long(99))
        XCTAssertEqual(value.objects.first?.data["Empty"], .list(type: 8, []))
        let copy = try IndividualTemplate.copy(value, kind: .block).clipboard()
        XCTAssertEqual(copy.palette, value.palette)
        XCTAssertEqual(copy.objects, value.objects)
        XCTAssertEqual(template.baseline, root)
    }

    func testEntityAndItemTemplatesDoNotConsumeAnUnusedBlockCatalog() throws {
        let failure: Result<BlockCatalog, Error> = .failure(WorldError.invalid("Unused block catalog"))
        for (kind, identifier) in [(IndividualKind.entity, "minecraft:cow"), (.item, "minecraft:diamond")] {
            let value = try IndividualTemplate.create(kind: kind, identifier: identifier, dataVersion: 3955, catalog: failure).clipboard(catalog: failure)
            XCTAssertTrue(value.isEntityOnly)
            XCTAssertEqual(value.entities?.count, 1)
            XCTAssertEqual(value.entities?.first?["id"]?.text, kind == .item ? "minecraft:item" : identifier)
        }
    }
}
