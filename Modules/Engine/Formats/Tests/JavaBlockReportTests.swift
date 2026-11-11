import Formats
import Foundation
import WorldModel
import XCTest

final class JavaBlockReportTests: XCTestCase {
    func testPlacementTypesMatchTheRawClientReportAndMountVariantsStayInTheCatalog() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "java-1.21.1-block-types", withExtension: "json", subdirectory: "Fixtures"))
        let types = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
        let catalog = try BlockCatalog.shared.get()
        XCTAssertEqual(Set(types.keys), Set(catalog.blocks.keys))
        for (name, definition) in catalog.blocks {
            XCTAssertEqual(definition.type, types[name], name)
            if let variants = definition.variants {
                XCTAssertEqual(variants["wall"] == nil, false, name)
                XCTAssertEqual(variants.values.contains(name), true, name)
                for variant in variants.values { XCTAssertEqual(catalog.blocks[variant]?.variants, variants, name) }
            }
        }
    }

    private struct DefaultStateReport: Decodable {
        struct State: Decodable {
            let isDefault: Bool
            let properties: [String: String]?
            enum CodingKeys: String, CodingKey {
                case isDefault = "default"
                case properties
            }
        }
        struct Definition: Decodable {
            let properties: [String: [String]]
            let states: [State]
        }
        let version: String
        let dataVersion: Int
        let blocks: [String: Definition]
    }

    private struct Report: Decodable {
        struct Definition: Decodable {
            let defaults: [String: String]
            let properties: [String: [String]]
        }
        let version: String
        let dataVersion: Int
        let blocks: [String: Definition]
    }

    func testVerifiedHistoricalSchemasMatchEveryReportedNameDefaultAndProperty() throws {
        for version in ["1.20.4", "1.20.5"] {
            let file = try XCTUnwrap(Bundle.module.url(forResource: "java-" + version + "-default-states.json", withExtension: "gz", subdirectory: "Fixtures"))
            let report = try JSONDecoder().decode(DefaultStateReport.self, from: Inflater.decode(Data(contentsOf: file)))
            XCTAssertEqual(report.version, version)
            XCTAssertEqual(report.blocks.count, version == "1.20.4" ? 1058 : 1060)
            let schema = try JavaBlockRegistry.schema(dataVersion: report.dataVersion)
            let definitions = try XCTUnwrap(schema.definitions)
            XCTAssertEqual(schema.names, Set(report.blocks.keys))
            for name in report.blocks.keys.sorted() {
                let expected = try XCTUnwrap(report.blocks[name])
                let actual = try XCTUnwrap(definitions[name], name)
                XCTAssertEqual(expected.states.count, 1)
                XCTAssertTrue(expected.states[0].isDefault)
                let defaults = expected.states[0].properties ?? [:]
                XCTAssertEqual(actual.defaults, defaults, name)
                XCTAssertEqual(Set(actual.properties.keys), Set(expected.properties.keys), name)
                XCTAssertNil(schema.restriction(.init(name: name, properties: defaults)), name)
                for (property, values) in expected.properties {
                    XCTAssertEqual(Set(actual.properties[property] ?? []), Set(values), name + "[" + property + "]")
                    for value in values {
                        var properties = defaults
                        properties[property] = value
                        XCTAssertNil(schema.restriction(.init(name: name, properties: properties)), name)
                    }
                }
                XCTAssertNotNil(schema.restriction(.init(name: name, properties: ["oracle_invalid": "0"])), name)
            }
        }
    }

    func testCurrentCatalogAndVersionRegistryMatchEveryNameDefaultAndPropertyInMojangsReport() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "java-1.21.1-blocks", withExtension: "json", subdirectory: "Fixtures"))
        let report = try JSONDecoder().decode(Report.self, from: Data(contentsOf: file))
        let catalog = try BlockCatalog.shared.get()
        XCTAssertEqual(catalog.version, report.version)
        XCTAssertEqual(catalog.dataVersion, report.dataVersion)
        XCTAssertEqual(Set(catalog.blocks.keys), Set(report.blocks.keys))
        XCTAssertEqual(try JavaBlockRegistry.names(dataVersion: report.dataVersion), Set(report.blocks.keys))
        for name in report.blocks.keys.sorted() {
            let expected = try XCTUnwrap(report.blocks[name])
            let actual = try XCTUnwrap(catalog.blocks[name], name)
            XCTAssertEqual(actual.defaults, expected.defaults, name)
            XCTAssertEqual(try catalog.state(name).properties, expected.defaults, name)
            XCTAssertEqual(Set(actual.properties.keys), Set(expected.properties.keys), name)
            for (property, values) in expected.properties {
                XCTAssertEqual(Set(actual.properties[property] ?? []), Set(values), name + "[" + property + "]")
                for value in values {
                    let state = try catalog.state(name + "[" + property + "=" + value + "]")
                    var properties = expected.defaults
                    properties[property] = value
                    XCTAssertEqual(state.properties, properties, state.identifier)
                }
            }
        }
        XCTAssertThrowsError(try catalog.state("minecraft:oak_log[axis=invalid]"))
        XCTAssertThrowsError(try catalog.state("minecraft:stone[oracle_invalid=0]"))
    }
}
