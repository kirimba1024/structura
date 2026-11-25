import Formats
import XCTest

final class JavaItemRegistryTests: XCTestCase {
    func testNativeRegistriesIncludeTechnicalItemsAndRespectVersionedIdentifiers() throws {
        let old = try JavaItemRegistry.names(gameVersion: 3700)
        let modern = try JavaItemRegistry.names(gameVersion: 3955)
        XCTAssertTrue(old.contains("minecraft:debug_stick"))
        XCTAssertTrue(old.contains("minecraft:knowledge_book"))
        XCTAssertTrue(old.contains("minecraft:barrier"))
        XCTAssertTrue(old.contains("minecraft:gold_ingot"))
        XCTAssertFalse(old.contains("minecraft:heavy_core"))
        XCTAssertTrue(modern.contains("minecraft:heavy_core"))
        XCTAssertFalse(modern.contains("minecraft:copper_nugget"))
        XCTAssertThrowsError(try JavaItemRegistry.validateChoice("minecraft:heavy_core", previous: "minecraft:diamond", gameVersion: 3700, fromCatalog: true))
        XCTAssertThrowsError(
            try JavaItemRegistry.validateChoice("minecraft:copper_nugget", previous: "minecraft:diamond", gameVersion: 3955, fromCatalog: true))
        try JavaItemRegistry.validateChoice("minecraft:heavy_core", previous: "minecraft:diamond", gameVersion: 3955, fromCatalog: true)
        try JavaItemRegistry.validateChoice("minecraft:gold_ingot", previous: "minecraft:diamond", gameVersion: 3700, fromCatalog: true)
    }

    func testExistingUnsupportedAndExplicitCustomIdentifiersKeepTheirMeaning() throws {
        try JavaItemRegistry.validateChoice("minecraft:heavy_core", previous: "heavy_core", gameVersion: 3700, fromCatalog: true)
        try JavaItemRegistry.validateChoice("mod:widget", previous: "minecraft:diamond", gameVersion: 3700, fromCatalog: true)
        try JavaItemRegistry.validateChoice("minecraft:custom_widget", previous: "minecraft:diamond", gameVersion: 3700, fromCatalog: false)
        XCTAssertThrowsError(
            try JavaItemRegistry.validateChoice("minecraft:custom_widget", previous: "minecraft:diamond", gameVersion: 3700, fromCatalog: true))
        XCTAssertThrowsError(try JavaItemRegistry.validateChoice("minecraft:air", previous: "minecraft:diamond", gameVersion: 3955, fromCatalog: true))
    }

    func testAnUnknownGameVersionCannotAcceptAnAutomaticCatalogChoice() throws {
        XCTAssertThrowsError(try JavaItemRegistry.names(gameVersion: 0))
        XCTAssertThrowsError(try JavaItemRegistry.validateChoice("minecraft:stone", previous: "minecraft:diamond", gameVersion: 0, fromCatalog: true))
        try JavaItemRegistry.validateChoice("mod:widget", previous: "minecraft:diamond", gameVersion: 0, fromCatalog: true)
        try JavaItemRegistry.validateChoice("minecraft:diamond", previous: "minecraft:diamond", gameVersion: 0, fromCatalog: true)
    }
}
