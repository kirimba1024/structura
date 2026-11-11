import Assets
import Formats
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class BlockCatalogGeometryTests: XCTestCase {
    func testEveryJava1211BlockStateHasKnownGeometryTexturesOrIntentionalInvisibility() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        let catalog = try BlockCatalog.shared.get()
        XCTAssertEqual(catalog.version, "1.21.1")
        XCTAssertEqual(catalog.blocks.count, 1060)
        let empty = emptyStates(catalog)
        let invisible: Set<String> = ["minecraft:barrier", "minecraft:light", "minecraft:moving_piston", "minecraft:structure_void"]
        let fluids: Set<String> = ["minecraft:water", "minecraft:lava", "minecraft:bubble_column"]
        XCTAssertEqual(empty.count, 53)
        var checked = 0
        var failures: [String] = []
        for (name, definition) in catalog.blocks.sorted(by: { $0.key < $1.key }) {
            for state in states(name, definition) {
                checked += 1
                if state.isAir { continue }
                if let special = objects.block(state) {
                    if !special.allSatisfy(\.valid) { failures.append(state.identifier + ": invalid special geometry") }
                    if special.isEmpty && !invisible.contains(name) { failures.append(state.identifier + ": unexpected empty special model") }
                    if name != "minecraft:bell" { continue }
                }
                let block = RenderBlock(state: state, materials: materials)
                if fluids.contains(name) {
                    if block.fallback?.faces.contains(0) != false { failures.append(state.identifier + ": missing fluid texture") }
                    continue
                }
                if block.approximate || block.fallback != nil { failures.append(state.identifier + ": approximate geometry or fallback cube") }
                if block.isAir != empty.contains(state) { failures.append(state.identifier + ": unexpected visibility") }
                for group in block.groups {
                    for choice in group.choices {
                        for face in choice.model.faces {
                            if face.texture == 0 || Int(face.texture) >= materials.textures.count {
                                failures.append(state.identifier + ": missing face texture")
                            }
                            if face.shape >= RenderModelShapeOffset && Int(face.shape - RenderModelShapeOffset) >= (materials.models?.quads.count ?? 0) {
                                failures.append(state.identifier + ": invalid model geometry reference")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(checked, 26684)
        XCTAssertTrue(failures.isEmpty, "\(failures.count) catalog failures:\n" + failures.prefix(80).joined(separator: "\n"))
    }

    func testPistonBodiesAndHeadsUseTheirBlockGeometryForEveryVariant() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        let catalog = try BlockCatalog.shared.get()
        var checked = 0
        for name in ["minecraft:piston", "minecraft:sticky_piston", "minecraft:piston_head"] {
            for state in states(name, try XCTUnwrap(catalog.blocks[name])) {
                checked += 1
                XCTAssertNil(objects.block(state), state.identifier)
                let block = RenderBlock(state: state, materials: materials)
                XCTAssertFalse(block.isAir, state.identifier)
                XCTAssertFalse(block.approximate, state.identifier)
                XCTAssertNil(block.fallback, state.identifier)
                let faces = block.groups.flatMap { $0.choices.flatMap { $0.model.faces } }
                XCTAssertFalse(faces.isEmpty, state.identifier)
                XCTAssertTrue(faces.allSatisfy { $0.texture != 0 && materials.textures[Int($0.texture)].name.hasPrefix("piston_") }, state.identifier)
            }
        }
        XCTAssertEqual(checked, 48)
    }

    func testAllFiftyThreeIntentionallyEmptyPlantAndWallStatesHaveNoFallbackCube() throws {
        let materials = try TestResources.java1211Materials()
        let catalog = try BlockCatalog.shared.get()
        let empty = emptyStates(catalog)
        XCTAssertEqual(empty.count, 53)
        for state in empty {
            let block = RenderBlock(state: state, materials: materials)
            XCTAssertTrue(block.isAir, state.identifier)
            XCTAssertFalse(block.approximate, state.identifier)
            XCTAssertNil(block.fallback, state.identifier)
            XCTAssertTrue(block.boundary.allSatisfy(\.isEmpty), state.identifier)
            XCTAssertTrue(block.occlusion.allSatisfy(\.isEmpty), state.identifier)
        }
    }

    private func emptyStates(_ catalog: BlockCatalog) -> Set<BlockState> {
        var result = Set((0...2).map { BlockState(name: "minecraft:pitcher_crop", properties: ["half": "upper", "age": String($0)]) })
        for (name, definition) in catalog.blocks where definition.type == "minecraft:wall" {
            for waterlogged in ["false", "true"] {
                result.insert(
                    BlockState(
                        name: name, properties: ["up": "false", "north": "none", "east": "none", "south": "none", "west": "none", "waterlogged": waterlogged]))
            }
        }
        return result
    }

    private func states(_ name: String, _ definition: BlockCatalog.Definition) -> [BlockState] {
        var combinations: [[String: String]] = [[:]]
        for (key, values) in definition.properties.sorted(by: { $0.key < $1.key }) {
            combinations = combinations.flatMap { properties in values.map { value in properties.merging([key: value]) { _, new in new } } }
        }
        return combinations.map { BlockState(name: name, properties: $0) }
    }
}
