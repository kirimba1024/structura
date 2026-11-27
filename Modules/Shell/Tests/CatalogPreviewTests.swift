import Analysis
import AppKit
import Assets
import DataUI
import Document
import Formats
import Meshing
import Minecraft
import TestSupport
import WorldModel
import XCTest

@MainActor final class CatalogPreviewTests: XCTestCase {
    func testSuppliedCatalogFailureIsVisibleInThePreview() async {
        let materials = MaterialLibrary(textures: [], layers: [:], blockCatalog: .failure(WorldError.invalid("Catalog preview refused")))
        let preview = CatalogPreview()
        await preview.load("minecraft:stone", kind: "block", materials: materials, motion: false)
        XCTAssertTrue(preview.problem?.contains("Catalog preview refused") == true)
        XCTAssertTrue(preview.frames.isEmpty)
        XCTAssertFalse(preview.running)
    }

    func testPreparationFailureIsVisibleAndCancellationAndMissingModelsStayDistinct() async throws {
        let materials = try TestResources.java1211Materials()
        let data: NBT = .compound([
            "id": .string("minecraft:text_display"), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
            "text": .string(
                String(decoding: try JSONSerialization.data(withJSONObject: ["text": String(repeating: "W", count: 1200), "bold": true]), as: UTF8.self)),
            "shadow": .byte(1), "background": .int(0),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let preview = CatalogPreview()
        await preview.load(entity.id, kind: "entity", materials: materials, motion: false, entity: entity)
        XCTAssertTrue(preview.problem?.contains("4,096") == true)
        XCTAssertTrue(preview.frames.isEmpty)
        XCTAssertFalse(preview.running)
        await preview.load("minecraft:no_such_entity", kind: "entity", materials: materials, motion: false)
        XCTAssertNil(preview.problem)
        XCTAssertTrue(preview.frames.isEmpty)
        let cancelled = Task { await preview.load(entity.id, kind: "entity", materials: materials, motion: false, entity: entity) }
        await Task.yield()
        cancelled.cancel()
        await cancelled.value
        XCTAssertNil(preview.problem)
        await preview.load("minecraft:pig", kind: "entity", materials: materials, motion: false)
        XCTAssertNil(preview.problem)
        XCTAssertFalse(preview.frames.isEmpty)
    }

    func testFlatDropIconKeepsTheOriginalTexturePixelsAndAspectRatio() throws {
        let materials = try TestResources.java1211Materials()
        let atlas = try XCTUnwrap(materials.objects?.atlas)
        let tile = try XCTUnwrap(atlas.tiles["item/porkchop"])
        let image = try XCTUnwrap(ResourcePreview.image("minecraft:porkchop", materials: materials))
        XCTAssertEqual(image.width, Int(tile.size.x))
        XCTAssertEqual(image.height, Int(tile.size.y))
        for y in 0..<image.height {
            let offset = (Int(tile.origin.x) + (Int(tile.origin.y) + y) * atlas.width) * 4
            XCTAssertEqual(Array(image.pixels[y * image.width * 4..<(y + 1) * image.width * 4]), Array(atlas.pixels[offset..<offset + image.width * 4]))
        }
    }

    func testChangingOtherSidesRetainsTheReadyFrameUntilItsReplacementIsComplete() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        await preview.load("minecraft:pig", kind: "entity", materials: materials, motion: false)
        let first = try XCTUnwrap(preview.frames.first)
        let loading = Task { await preview.load("minecraft:pig", kind: "entity", materials: materials, motion: false, views: 4) }
        await Task.yield()
        XCTAssertTrue(preview.frames.first === first)
        await loading.value
        XCTAssertEqual(preview.frames.count, 4)
        let next = Task { await preview.load("minecraft:pig", kind: "entity", materials: materials, motion: false, views: 1) }
        await Task.yield()
        next.cancel()
        await next.value
        XCTAssertEqual(preview.frames.count, 4)
    }
    func testOneHoveredModelHasBoundedRotationFramesAndCanReturnToIcons() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        for (id, kind) in [("minecraft:pig", "entity"), ("minecraft:diamond_sword", "item"), ("minecraft:area_effect_cloud", "entity")] {
            await preview.load(id, kind: kind, materials: materials)
            XCTAssertEqual(preview.identifier, id)
            XCTAssertEqual(preview.frames.count, 72)
            XCTAssertEqual(Set(preview.frames.map { "\($0.width)×\($0.height)" }).count, 1)
            XCTAssertTrue(preview.frames.allSatisfy { $0.width <= 64 && $0.height <= 64 })
            let first = try XCTUnwrap(preview.frames.first?.dataProvider?.data)
            let quarter = try XCTUnwrap(preview.frames.dropFirst(18).first?.dataProvider?.data)
            XCTAssertNotEqual(first as Data, quarter as Data)
        }
        await preview.load(nil, kind: nil, materials: materials)
        XCTAssertNil(preview.identifier)
        XCTAssertTrue(preview.frames.isEmpty)
        await preview.load("minecraft:pig", kind: "entity", materials: materials, motion: false)
        XCTAssertEqual(preview.frames.count, 1)
        let old = Task { await preview.load("minecraft:cow", kind: "entity", materials: materials) }
        await Task.yield()
        await preview.load(nil, kind: nil, materials: materials)
        await old.value
        XCTAssertNil(preview.identifier)
        XCTAssertTrue(preview.frames.isEmpty)
    }

    func testBlockItemsUseTheirBlockGeometryInsteadOfDroppedItemMarkers() throws {
        let materials = try TestResources.materials()
        for name in ["acacia_stairs", "bamboo_pressure_plate", "oak_fence", "redstone_lamp", "piston", "chest", "white_bed", "oak_sign"] {
            let id = "minecraft:" + name
            let item = try XCTUnwrap(ResourcePreview.mesh(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion))
            let block = try XCTUnwrap(ResourcePreview.mesh(id, kind: "block", materials: materials, dataVersion: MinecraftTarget.dataVersion))
            XCTAssertFalse(item.faces.isEmpty, id)
            XCTAssertEqual(item.limitations, block.limitations, id)
            let expected = try OrthographicRaster.thumbnail(block, materials: materials, side: 64, yaw: 0.64, fit: true)
            let actual = try XCTUnwrap(ResourcePreview.catalog(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: true))
            XCTAssertTrue(actual.pixels == expected.pixels, id)
            try snapshot(actual, name: name)
        }
    }

    func testFlatItemsStartWithAReadableFaceInsteadOfAnEdge() throws {
        let materials = try TestResources.materials()
        for name in ["diamond_sword", "apple", "egg", "redstone"] {
            let id = "minecraft:" + name
            let image = try XCTUnwrap(ResourcePreview.catalog(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: true))
            let visible = (0..<image.width * image.height).filter { image.pixels[$0 * 4 + 3] > 0 }
            let xs = visible.map { $0 % image.width }
            let ys = visible.map { $0 / image.width }
            let width = try XCTUnwrap(xs.max()) - XCTUnwrap(xs.min()) + 1
            let height = try XCTUnwrap(ys.max()) - XCTUnwrap(ys.min()) + 1
            XCTAssertGreaterThan(width, height / 2, id)
            try snapshot(image, name: name)
        }
    }

    func testEntireItemCatalogAvoidsDroppedItemMarkers() throws {
        let materials = try TestResources.materials()
        let guide = try materials.guide ?? ResourceGuide.catalog.get()
        let items = guide.entries.filter { $0.kinds.contains("item") }
        XCTAssertFalse(items.isEmpty)
        var markers: [String] = []
        for entry in items {
            if let mesh = try ResourcePreview.mesh(entry.id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion),
                mesh.limitations.contains(MeshApproximation.entity("minecraft:item"))
            {
                markers.append(entry.id)
            }
        }
        XCTAssertTrue(markers.isEmpty, markers.joined(separator: ", "))
    }

    func testUnavailableItemModelsDoNotBecomeWorldEntityMarkers() throws {
        let materials = try TestResources.materials()
        for id in ["example:diamond_sword", "minecraft:no_such_item"] {
            XCTAssertNil(try ResourcePreview.mesh(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion), id)
            XCTAssertNil(try ResourcePreview.catalog(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: true), id)
        }
    }

    func testUnavailableEntityModelsDoNotShowSceneBoundsInTheCatalog() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        for id in ["example:chicken", "minecraft:no_such_entity"] {
            XCTAssertNil(try ResourcePreview.mesh(id, kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion), id)
            XCTAssertNil(try ResourcePreview.catalog(id, kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: true), id)
            await preview.load(id, kind: "entity", materials: materials, motion: false)
            XCTAssertTrue(preview.frames.isEmpty, id)
        }
    }

    func testWorldItemModelsAndMissingBoundsHaveReadableOffscreenImages() throws {
        let materials = try TestResources.java1211Materials()
        for id in ["minecraft:acacia_stairs", "minecraft:shield", "minecraft:clock", "example:unavailable"] {
            let data = try EntityCreation(kind: .item, identifier: id).build(at: .zero, dataVersion: 3955)
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
            let mesh = try SurfaceMesh.build(entity: entity, materials: materials)
            let image = try OrthographicRaster.thumbnail(mesh, materials: materials, side: 96, yaw: 0.64)
            XCTAssertGreaterThan(image.pixels.enumerated().filter { $0.offset % 4 == 3 && $0.element > 0 }.count, 50, id)
            try snapshot(image, name: "world-" + id.replacingOccurrences(of: ":", with: "-"))
            XCTAssertEqual(entity.data, data)
        }
    }

    func testHoveredFirstFrameMatchesTheCatalogForBlocksAndFlatItems() async throws {
        let materials = try TestResources.materials()
        let preview = CatalogPreview()
        for id in ["minecraft:acacia_stairs", "minecraft:diamond_sword"] {
            let image = try XCTUnwrap(ResourcePreview.catalog(id, kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion, models: true))
            await preview.load(id, kind: "item", materials: materials, motion: false)
            let expected = try XCTUnwrap(OrthographicRaster.fitted([image]).first)
            let first = try XCTUnwrap(preview.frames.first)
            XCTAssertEqual(first.width, expected.width)
            XCTAssertEqual(first.height, expected.height)
            XCTAssertEqual(try XCTUnwrap(first.dataProvider?.data) as Data, Data(expected.pixels), id)
        }
        await preview.load("example:diamond_sword", kind: "item", materials: materials, motion: false)
        XCTAssertTrue(preview.frames.isEmpty)
    }

    private func snapshot(_ image: RasterImage, name: String) throws {
        let pixels = try XCTUnwrap(PixelImage.rgba(Data(image.pixels), width: image.width, height: image.height))
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
