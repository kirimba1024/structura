import Formats
import Foundation
import WorldModel
import XCTest

final class BlockCatalogFingerprintTests: XCTestCase {
    func testDecodedCatalogKeepsOptionalCoverageAndHasAStableDefinitionFingerprint() throws {
        let a = Data(
            #"{"version":"test","dataVersion":3955,"blocks":{"minecraft:test":{"defaults":{"lit":"false","facing":"north"},"properties":{"lit":["false","true"],"facing":["north","east"]}}}}"#
                .utf8)
        let b = Data(
            #"{"blocks":{"minecraft:test":{"properties":{"facing":["north","east"],"lit":["false","true"]},"defaults":{"facing":"north","lit":"false"}}},"dataVersion":3955,"version":"test"}"#
                .utf8)
        let first = try JSONDecoder().decode(BlockCatalog.self, from: a)
        let second = try JSONDecoder().decode(BlockCatalog.self, from: b)
        XCTAssertNil(first.replaceable)
        XCTAssertEqual(first.fingerprint.count, 32)
        XCTAssertEqual(first.fingerprint, second.fingerprint)
        XCTAssertEqual(try first.state("test"), BlockState(name: "minecraft:test", properties: ["lit": "false", "facing": "north"]))
        let complete = BlockCatalog(version: first.version, dataVersion: first.dataVersion, blocks: first.blocks)
        XCTAssertNotEqual(complete.fingerprint, first.fingerprint)
        XCTAssertEqual(complete.replaceable, [])
    }

    func testDefaultsPropertiesTypeVariantsAndReplaceabilityAllParticipateInTheFingerprint() {
        let base = BlockCatalog.Definition(defaults: ["facing": "north"], properties: ["facing": ["north", "east"]])
        let original = BlockCatalog(version: "test", dataVersion: 3955, blocks: ["minecraft:test": base])
        let changed = [
            BlockCatalog(version: "other", dataVersion: 3955, blocks: original.blocks),
            BlockCatalog(version: "test", dataVersion: 3700, blocks: original.blocks),
            BlockCatalog(version: "test", dataVersion: 3955, blocks: ["minecraft:other": base]),
            BlockCatalog(version: "test", dataVersion: 3955, blocks: ["minecraft:test": .init(defaults: ["facing": "east"], properties: base.properties)]),
            BlockCatalog(version: "test", dataVersion: 3955, blocks: ["minecraft:test": .init(defaults: base.defaults, properties: ["facing": ["north"]])]),
            BlockCatalog(
                version: "test", dataVersion: 3955, blocks: ["minecraft:test": .init(defaults: base.defaults, properties: base.properties, type: "bed")]),
            BlockCatalog(
                version: "test", dataVersion: 3955, blocks: ["minecraft:test": .init(defaults: base.defaults, properties: base.properties, variants: [:])]),
            BlockCatalog(version: "test", dataVersion: 3955, blocks: original.blocks, replaceable: ["minecraft:test"]),
        ]
        XCTAssertEqual(Set(changed.map(\.fingerprint)).count, changed.count)
        XCTAssertTrue(changed.allSatisfy { $0.fingerprint != original.fingerprint })
    }
}
