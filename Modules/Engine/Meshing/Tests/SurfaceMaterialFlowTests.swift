import Assets
import Formats
import Foundation
import Meshing
import RenderStyle
import TestSupport
import WorldModel
import XCTest

final class SurfaceMaterialFlowTests: XCTestCase {
    func testPotUsesNativeSolidGeometryAndKeepsEachSherdOnItsSide() throws {
        let materials = try TestResources.java1211Materials()
        let library = try XCTUnwrap(materials.objects)
        let state = try BlockCatalog.resolve("minecraft:decorated_pot")
        let original = try XCTUnwrap(library.block(state))
        XCTAssertEqual(original.count, 28)
        XCTAssertTrue(original.allSatisfy { $0.surface.alpha == .opaque && $0.singleSided && !$0.surface.mipmapped })
        XCTAssertEqual(original.flatMap(\.points).map(\.y).max()!, 1.24375, accuracy: 0.00001)
        let faces = try XCTUnwrap(library.blocks["decorated_pot"]?[""])
        XCTAssertEqual(Array(faces.prefix(4)).map(\.direction), ["north", "west", "east", "south"])
        let names = ["angler", "arms_up", "prize", "skull"]
        let data: NBT = .compound([
            "sherds": .list(type: 8, names.map { .string("minecraft:" + $0 + "_pottery_sherd") }), "Foreign": .long(9_007_199_254_740_993),
        ])
        var approximate = Set<String>()
        let changed = BlockObjectDetails(library: library).apply(original, state: state, data: data, approximate: &approximate)
        XCTAssertTrue(approximate.isEmpty)
        for index in 0..<4 {
            let expected = ObjectModels.bake(faces[index], atlas: library.atlas, texture: "entity/decorated_pot/" + names[index] + "_pottery_pattern")
            XCTAssertEqual(changed[index].geometry.uv0, expected.geometry.uv0)
            XCTAssertEqual(changed[index].surface, original[index].surface)
            XCTAssertEqual(changed[index].points, original[index].points)
        }
        XCTAssertEqual(data["Foreign"], .long(9_007_199_254_740_993))
    }

    func testNativeBlendKeepsFullTintAlphaThroughCardPreviewAndBlockItems() throws {
        let materials = try TestResources.java1211Materials()
        let objects = try XCTUnwrap(materials.objects)
        for (name, surface) in [
            ("stone", BlockSurface.opaque), ("glass", .cutout), ("oak_leaves", .cutoutMipped), ("slime_block", .translucent), ("honey_block", .translucent),
            ("frosted_ice", .translucent),
        ] {
            let state = try BlockCatalog.resolve("minecraft:" + name)
            let value = BlockClipboard(dataVersion: 3955, size: .init(repeating: 1), palette: [state], indices: [0], objects: [])
            let mesh = try SurfaceMesh.build(value, materials: materials)
            let card = try SelectionModel.build(mesh, materials: materials)
            XCTAssertFalse(mesh.faces.isEmpty, name)
            XCTAssertTrue(mesh.faces.allSatisfy { $0.material == surface.material && $0.color.w == 1 }, name)
            XCTAssertEqual(card.translucent.count, surface == .translucent ? mesh.faces.count * 6 : 0, name)
            let preview = try PreviewGeometry.placement(value, at: .zero, materials: materials)
            XCTAssertTrue(preview.vertices.allSatisfy { UInt32($0.position.w) == surface.material.flags }, name)
            let display = try XCTUnwrap(
                WorldEntity.read(
                    .list(
                        type: 10,
                        [
                            .compound([
                                "id": .string("minecraft:block_display"),
                                "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "block_state": .compound(["Name": .string(state.name)]),
                            ])
                        ])
                ).first)
            let item = try XCTUnwrap(EntityItems(library: objects, materials: materials).quads(display), name)
            XCTAssertTrue(item.allSatisfy { $0.surface == surface.material && $0.texture != nil && $0.valid }, name)
            for quad in item {
                let moved = quad.creature().lit(0xf4).billboard(3).layered(6).translated(.init(2, 3, 4)).rotated(degrees: 90)
                let face = SurfaceMesh.unpack(moved, offset: .zero)
                XCTAssertEqual(face.material, surface.material, name)
                XCTAssertEqual(face.layer, 6, name)
                XCTAssertEqual(face.texture, quad.texture, name)
                XCTAssertEqual(moved.billboardIndex, 3)
                XCTAssertTrue(moved.isCreature)
            }
        }
    }

    func testRasterUsesMaterialRatherThanTintOrTextureSource() throws {
        let levels: [UInt8] = [0, 24, 26, 127, 128, 255]
        let modes: [BlockSurface] = [.opaque, .cutout, .cutoutMipped, .translucent, .tripwire]
        for alpha in levels {
            let rgba: [UInt8] = Array(repeating: [60, 30, 90, alpha], count: 256).flatMap { $0 }
            let materials = MaterialLibrary(textures: [.init(name: "alpha", rgba: rgba)], layers: [:])
            for mode in modes {
                let face = SurfaceFace(
                    points: ModelGeometry.points(4, lo: .zero, hi: .init(repeating: 1)), uv: [.zero, .zero, .zero, .zero], texture: 0,
                    color: .init(repeating: 1), material: mode.material)
                let image = try OrthographicRaster.tile(.init(faces: [face], limitations: []), materials: materials, projection: .north, side: 16)
                let expected: UInt8 = Float(alpha) / 255 < mode.material.cutoff ? 0 : mode.material.alpha == .blend ? alpha : 255
                XCTAssertEqual(image.pixels[(8 + 8 * 16) * 4 + 3], expected, "\(mode) / \(alpha)")
                let back = try OrthographicRaster.tile(.init(faces: [face], limitations: []), materials: materials, projection: .south, side: 16)
                XCTAssertTrue(back.pixels.allSatisfy { $0 == 0 }, "Backface \(mode)")
            }
        }
    }

    func testExistingClothingOrderIsExplicitInSurfaceAndCard() throws {
        let materials = try TestResources.java1211Materials()
        let entity = try XCTUnwrap(
            WorldEntity.read(
                .list(
                    type: 10,
                    [
                        .compound([
                            "id": .string("minecraft:villager"),
                            "Pos": .list(type: 6, [.double(0.5), .double(0), .double(0.5)]),
                            "VillagerData": .compound(["type": .string("minecraft:taiga"), "profession": .string("minecraft:farmer"), "level": .int(5)]),
                        ])
                    ])
            ).first)
        let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
        let card = try SelectionModel.build(mesh, materials: materials)
        XCTAssertEqual(Set(mesh.faces.map(\.layer)), [0, 1, 2, 3])
        XCTAssertEqual(card.opaque.count, mesh.faces.filter { $0.layer == 0 }.count * 6)
        XCTAssertEqual(card.overlays.count, mesh.faces.filter { $0.layer > 0 }.count * 6)
        XCTAssertTrue(card.overlays.allSatisfy { UInt32($0.position.w) >> RenderPreviewLayerShift > 0 })
        XCTAssertEqual(MemoryLayout<ObjectQuad>.stride, 112)
        XCTAssertEqual(MemoryLayout<PreviewVertex>.stride, 48)
    }

    func testRasterMinificationUsesNativeMipmapPolicy() throws {
        let pixels: [UInt8] = (0..<256).flatMap { index in
            let value: UInt8 = ((index % 16) + (index / 16)) % 2 == 0 ? 0 : 255
            return [value, value, value, 255]
        }
        let materials = MaterialLibrary(textures: [.init(name: "checker", rgba: pixels)], layers: [:])
        for (mode, mipped) in [(BlockSurface.opaque, true), (.cutout, false)] {
            let face = SurfaceFace(
                points: ModelGeometry.points(4, lo: .zero, hi: .init(repeating: 1)), uv: [.init(0, 1), .init(1, 1), .init(1, 0), .init(0, 0)], texture: 0,
                color: .init(repeating: 1), material: mode.material)
            let image = try OrthographicRaster.tile(.init(faces: [face], limitations: []), materials: materials, projection: .north, side: 1)
            XCTAssertEqual(image.pixels[3], 255)
            if mipped { XCTAssertLessThanOrEqual(abs(Int(image.pixels[0]) - 188), 1) } else { XCTAssertEqual(image.pixels[0], 0) }
        }
    }
}
