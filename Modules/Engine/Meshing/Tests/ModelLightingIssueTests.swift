import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class ModelLightingIssueTests: XCTestCase {
    func testFlatPlantsKeepPhysicalSavedLightWithoutGeometryWarnings() throws {
        let materials = try TestResources.java1211Materials()
        let point = BlockPosition(x: -1, y: 15, z: -1)
        for name in ["short_grass", "tall_grass", "sugar_cane", "dandelion", "fern", "dead_bush"] {
            let state = try BlockCatalog.resolve(name)
            let block = RenderBlock(state: state, materials: materials)
            XCTAssertEqual(block.luminance, 0, name)
            XCTAssertFalse(block.groups.isEmpty, name)
            XCTAssertTrue(block.groups.flatMap(\.choices).allSatisfy { !$0.model.ambientOcclusion && $0.model.approximateLighting }, name)
            for level: UInt8 in [0, 0xf0, 0x0c, 0x7b] {
                let columns = MeshColumnsFixture.columns([point: state], around: point) { $0 == point ? level : 0xa3 }
                let packet = TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
                XCTAssertFalse(packet.opaque.isEmpty, name)
                XCTAssertTrue(packet.issues.isEmpty, "\(name): \(packet.issues)")
                XCTAssertTrue(packet.opaque.allSatisfy { $0.savedLight == RenderUniformCornerLight(UInt32(level)) }, name)
                XCTAssertTrue(packet.opaque.allSatisfy { $0.surface >> RenderAmbientShift & 255 == 0 }, name)
            }
        }
    }

    func testFlatModelsDoNotRequireLuminanceButSmoothModelsStillReportItsAbsence() throws {
        let verified = try TestResources.java1211Materials()
        let materials = MaterialLibrary(textures: verified.textures, layers: verified.layers, models: verified.models)
        for name in ["short_grass", "sugar_cane", "stone"] {
            let state = try BlockCatalog.resolve(name)
            XCTAssertNil(RenderBlock(state: state, materials: materials).luminance)
            let packet = try packet(state, materials: materials)
            XCTAssertFalse(packet.opaque.isEmpty)
            XCTAssertEqual(packet.issues.contains(TerrainPacket.unverifiedLightingIssue), name == "stone", name)
            XCTAssertFalse(packet.issues.contains(TerrainPacket.approximateModelLightingIssue(for: state.name)), name)
        }
    }

    func testSmoothDripstoneNamesItsGeometryLimitationWithVerifiedProperties() throws {
        let materials = try TestResources.java1211Materials()
        for direction in ["up", "down"] {
            for thickness in ["tip", "frustum", "middle", "base", "tip_merge"] {
                let state = try BlockCatalog.resolve("pointed_dripstone[vertical_direction=\(direction),thickness=\(thickness)]")
                XCTAssertEqual(RenderBlock(state: state, materials: materials).luminance, 0)
                let packet = try packet(state, materials: materials)
                XCTAssertFalse(packet.opaque.isEmpty)
                XCTAssertEqual(
                    packet.issues,
                    ["Smooth lighting is approximate for minecraft:pointed_dripstone because its model has non-axis-aligned geometry."])
            }
        }
    }

    func testEmissionChoosesFlatForTiltedGeometryWithoutHidingTheUnlitLimitation() throws {
        let materials = try tiltedMaterials(name: "redstone_lamp", verified: true)
        for lit in [false, true] {
            let state = try BlockCatalog.resolve("redstone_lamp[lit=\(lit)]")
            let packet = try packet(state, materials: materials)
            XCTAssertEqual(packet.opaque.count, 1)
            XCTAssertFalse(packet.issues.contains(TerrainPacket.unverifiedLightingIssue))
            XCTAssertEqual(packet.issues.contains(TerrainPacket.approximateModelLightingIssue(for: state.name)), !lit)
            XCTAssertEqual(packet.opaque.first?.savedLight, 0x7b7b_7b7b)
        }
    }

    func testMissingNativePropertiesAndTiltedSmoothGeometryKeepSeparateReasons() throws {
        let materials = try tiltedMaterials(name: "test", verified: false)
        let state = BlockState(name: "minecraft:test", properties: [:])
        let packet = try packet(state, materials: materials)
        XCTAssertEqual(packet.opaque.count, 1)
        XCTAssertEqual(
            packet.issues,
            [TerrainPacket.unverifiedLightingIssue, TerrainPacket.approximateModelLightingIssue(for: state.name)])
    }

    private func packet(_ state: BlockState, materials: MaterialLibrary) throws -> TerrainPacket {
        let point = BlockPosition(x: 8, y: 8, z: 8)
        let columns = MeshColumnsFixture.columns([point: state], around: point) { _ in 0x7b }
        return TerrainMesher.build(try XCTUnwrap(columns[point.column]), neighbors: columns, materials: materials, merge: false)
    }

    private func tiltedMaterials(name: String, verified: Bool) throws -> MaterialLibrary {
        let statePath = "assets/minecraft/blockstates/\(name).json"
        let modelPath = "assets/minecraft/models/block/tilted.json"
        let files = [
            statePath: Data(#"{"variants":{"":{"model":"block/tilted"}}}"#.utf8),
            modelPath: Data(
                #"{"elements":[{"from":[0,0,0],"to":[16,8,16],"rotation":{"origin":[8,8,8],"axis":"z","angle":22.5},"faces":{"east":{"texture":"block/stone"}}}]}"#
                    .utf8),
        ]
        let models = try BlockModelLoader(layers: ["stone": 1], opaque: [1]) { files[$0] }.load(states: [statePath])
        return MaterialLibrary(
            textures: (0...1).map { TexturePixels(name: "test/\($0)", rgba: Array(repeating: 255, count: TexturePixels.byteCount)) },
            layers: ["stone": 1], models: models, surfaceRules: try verified ? BlockRenderRules.load(version: "1.21.1") : nil)
    }
}
