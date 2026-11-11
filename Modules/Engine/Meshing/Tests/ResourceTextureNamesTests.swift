import Assets
import Formats
import Meshing
import TestSupport
import WorldModel
import XCTest

final class ResourceTextureNamesTests: XCTestCase {
    func testUnavailablePreparedCatalogDoesNotReturnAnEmptyTextureSelection() throws {
        let library = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Texture lookup catalog unavailable")))
        XCTAssertThrowsError(try ResourceTextureNames.block(BlockState(name: "minecraft:stone", properties: [:]), materials: library)) {
            XCTAssertTrue($0.localizedDescription.contains("Texture lookup catalog unavailable"))
        }
    }

    func testBlockDefaultsComeFromThePreparedMaterialCatalog() throws {
        let source = try TestResources.java1211Materials()
        let catalog = BlockCatalog(
            version: "prepared", dataVersion: 3955,
            blocks: ["minecraft:grass_block": .init(defaults: ["snowy": "true"], properties: ["snowy": ["false", "true"]])])
        let library = MaterialLibrary(textures: source.textures, layers: source.layers, models: source.models, blockCatalog: .success(catalog))
        let names = try ResourceTextureNames.block(BlockState(name: "minecraft:grass_block", properties: [:]), materials: library)
        XCTAssertEqual(names, try ResourceTextureNames.block(BlockCatalog.resolve("grass_block[snowy=true]"), materials: source))
        XCTAssertNotEqual(names, try ResourceTextureNames.block(BlockCatalog.resolve("grass_block[snowy=false]"), materials: source))
    }

    func testTexturesComeFromTheSelectedBlockEntityAndDroppedItem() throws {
        let materials = try TestResources.java1211Materials()
        let bed = try ResourceTextureNames.block(BlockState(name: "minecraft:blue_bed", properties: [:]), materials: materials)
        XCTAssertTrue(bed.contains("entity/bed/blue"))
        let cow = WorldEntity(id: "minecraft:cow", position: .zero, yaw: 0, data: .compound([:]))
        XCTAssertEqual(ResourceTextureNames.entity(cow, materials: materials), ["entity/cow/cow"])
        let item = WorldEntity(id: "minecraft:item", position: .zero, yaw: 0, data: .compound(["Item": .compound(["id": .string("minecraft:allium")])]))
        let names = ResourceTextureNames.entity(item, materials: materials)
        XCTAssertFalse(names.isEmpty)
        XCTAssertEqual(names, ResourceTextureNames.item("minecraft:allium", materials: materials))
        for textures in [bed, names, ResourceTextureNames.entity(cow, materials: materials)] {
            XCTAssertEqual(try ResourceTexture.load(textures, archives: materials.sourceArchives).count, textures.count)
        }
        XCTAssertTrue(try ResourceTextureNames.block(BlockState(name: "foreign:stone", properties: [:]), materials: materials).isEmpty)
    }

    func testPortalAndGatewayOriginalTexturesLoadForAJava1211RegionWithOrdinaryBlocks() throws {
        try verifyPortalTextures(TestResources.java1211Materials(), surface: "entity/end_portal")
    }

    func testModernPortalTexturesUseTheActualNestedClientPath() throws {
        let jar = MinecraftClient.jar("26.3")
        guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Minecraft 26.3 resources are not installed") }
        try verifyPortalTextures(MaterialLibrary.load(from: jar), surface: "entity/end_portal/end_portal")
    }

    private func verifyPortalTextures(_ materials: MaterialLibrary, surface: String) throws {
        let expected: Set<String> = ["minecraft:environment/end_sky", "minecraft:" + surface]
        let portals = try XCTUnwrap(materials.portals)
        XCTAssertEqual(portals.surfaceTextureName, surface)
        XCTAssertEqual(portals.originalTextureNames, expected)
        let states = ["minecraft:end_portal", "minecraft:end_gateway"].map { BlockState(name: $0, properties: [:]) }
        for state in states {
            let names = try ResourceTextureNames.block(state, materials: materials)
            XCTAssertEqual(names, expected, state.identifier)
            XCTAssertFalse(names.contains { $0.contains("structura/") }, state.identifier)
            let textures = try ResourceTexture.load(names, archives: materials.sourceArchives)
            XCTAssertEqual(textures.count, 2, state.identifier)
            try verifyOriginalPNGs(textures, names: expected, materials: materials)
        }
        let stone = BlockState(name: "minecraft:stone", properties: [:])
        let mixedNames = try (states + [stone]).reduce(into: Set<String>()) { names, state in
            names.formUnion(try ResourceTextureNames.block(state, materials: materials))
        }
        let mixedExpected = expected.union(["minecraft:block/stone"])
        XCTAssertEqual(mixedNames, mixedExpected)
        let textures = try ResourceTexture.load(mixedNames, archives: materials.sourceArchives)
        XCTAssertEqual(textures.count, 3)
        try verifyOriginalPNGs(textures, names: mixedExpected, materials: materials)
    }

    private func verifyOriginalPNGs(_ textures: [ResourceTexture], names: Set<String>, materials: MaterialLibrary) throws {
        let paths = Set(names.map { "assets/minecraft/textures/" + String($0.dropFirst("minecraft:".count)) + ".png" })
        XCTAssertEqual(Set(textures.map(\.id)), paths)
        let archive = try ZipArchive(url: XCTUnwrap(materials.sourceArchives.first), packs: Array(materials.sourceArchives.dropFirst()))
        for texture in textures {
            let original = try XCTUnwrap(archive.read(texture.id))
            XCTAssertEqual(texture.png, original, texture.id)
            XCTAssertEqual(Array(texture.png.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10], texture.id)
            XCTAssertGreaterThan(texture.image.width, 0)
            XCTAssertGreaterThan(texture.image.height, 0)
            XCTAssertEqual(texture.pixels.count, texture.image.width * texture.image.height * 4, texture.id)
        }
    }
}
