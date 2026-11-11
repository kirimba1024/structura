import Assets
import Foundation
import TestSupport
import WorldModel
import XCTest

final class BlockRenderRulesTests: XCTestCase {
    func testAll1060AssignmentsMatchTheIndependentNativeCapture() throws {
        struct Native: Decodable {
            struct Block: Decodable {
                private enum CodingKeys: String, CodingKey {
                    case layer
                    case cullBackfaces = "cull_backfaces"
                    case mipmap
                    case blending
                }

                let layer: String
                let cullBackfaces: Bool
                let mipmap: Bool
                let blending: Bool
            }
            let blocks: [String: Block]
        }
        let path = try TestResources.repositoryURL("docs/research/2026-10-28-render-surfaces/evidence/vanilla-render-contracts.json")
        let native = try JSONDecoder().decode(Native.self, from: Data(contentsOf: path))
        let rules = try XCTUnwrap(BlockRenderRules.load(version: "1.21.1"))
        XCTAssertEqual(Set(rules.rules.keys), Set(native.blocks.keys))
        XCTAssertEqual(rules.rules.count, 1060)
        for (id, expected) in native.blocks {
            let material = try XCTUnwrap(rules.rules[id]).surface.material
            XCTAssertEqual(material.alpha, expected.layer == "solid" ? .opaque : expected.blending ? .blend : .cutout, id)
            XCTAssertEqual(material.cutoff, expected.layer == "cutout" || expected.layer == "tripwire" ? 0.1 : expected.layer == "cutout_mipped" ? 0.5 : 0, id)
            XCTAssertEqual(material.singleSided, expected.cullBackfaces, id)
            XCTAssertEqual(material.mipmapped, expected.mipmap, id)
        }
    }

    func testNeighborRulesKeepTheNativeDirectionAndStateConditions() throws {
        let rules = try XCTUnwrap(BlockRenderRules.load(version: "1.21.1"))
        for name in ["glass", "slime_block", "honey_block", "frosted_ice", "blue_ice", "copper_grate"] {
            let state = BlockState(name: "minecraft:" + name, properties: [:])
            let rule = try XCTUnwrap(rules.rules[state.name])
            for side in 0..<6 { XCTAssertTrue(rule.skips(state, neighbor: state, side: side), name) }
        }
        let leaf = BlockState(name: "minecraft:oak_leaves", properties: [:])
        let roots = BlockState(name: "minecraft:mangrove_roots", properties: [:])
        for side in 0..<6 {
            XCTAssertFalse(try XCTUnwrap(rules.rules[leaf.name]).skips(leaf, neighbor: leaf, side: side))
            XCTAssertEqual(try XCTUnwrap(rules.rules[roots.name]).skips(roots, neighbor: roots, side: side), side == 2 || side == 3)
        }
        let pane = try XCTUnwrap(rules.rules["minecraft:glass_pane"])
        let first = BlockState(name: "minecraft:glass_pane", properties: ["east": "true"])
        let connected = BlockState(name: first.name, properties: ["west": "true", "waterlogged": "true"])
        let open = BlockState(name: first.name, properties: ["east": "true"])
        XCTAssertTrue(pane.skips(first, neighbor: connected, side: 1))
        XCTAssertTrue(pane.skips(connected, neighbor: first, side: 0))
        XCTAssertFalse(pane.skips(first, neighbor: open, side: 1))
        XCTAssertTrue(pane.skips(first, neighbor: open, side: 3))
        let other = BlockState(name: "minecraft:red_stained_glass_pane", properties: connected.properties)
        XCTAssertFalse(pane.skips(first, neighbor: other, side: 1))
        XCTAssertFalse(pane.skips(first, neighbor: connected, side: -1))
    }

    func testOcclusionAndUnsupportedResourcesAreExplicit() throws {
        let rules = try XCTUnwrap(BlockRenderRules.load(version: "1.21.1"))
        for name in ["stone", "grass_block", "blue_ice", "powder_snow"] { XCTAssertTrue(try XCTUnwrap(rules.rules["minecraft:" + name]).canOcclude, name) }
        for name in ["glass", "oak_leaves", "slime_block", "honey_block", "frosted_ice", "mangrove_roots"] {
            XCTAssertFalse(try XCTUnwrap(rules.rules["minecraft:" + name]).canOcclude, name)
        }
        XCTAssertNil(try BlockRenderRules.load(version: "26.3"))
        XCTAssertNil(rules.rules["other:glass"])
        XCTAssertNil(rules.rules["minecraft:unknown_glass"])
        XCTAssertEqual(
            rules.unsupportedModels(["minecraft:stone", "minecraft:item_frame", "minecraft:glow_item_frame", "other:glass", "minecraft:unknown_glass"]),
            ["minecraft:unknown_glass", "other:glass"])
    }
}
