import Analysis
import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import Meshing
import Minecraft
import TestSupport
import WorldModel
import XCTest

@MainActor final class ResourceIconIdentityTests: XCTestCase {
    func testFailedIconCanBeRetriedAndConfirmedAbsenceIsCached() async throws {
        let images = ResourceIconImages()
        let key = ResourceIconImages.Key(identifier: "fixture:retry")
        do {
            _ = try await images.image(key) { throw WorldError.invalid("Temporary failure") }
            XCTFail("The preparation failure must remain visible")
        } catch { XCTAssertEqual(error.localizedDescription, "Temporary failure") }
        let image = try await images.image(key) { RasterImage(width: 1, height: 1, pixels: [20, 40, 60, 255]) }
        XCTAssertEqual(image?.width, 1)
        let cached = try await images.image(key) { throw WorldError.invalid("A successful image was prepared again") }
        XCTAssertTrue(image === cached)
        let missing = ResourceIconImages.Key(identifier: "fixture:missing")
        let absent = try await images.image(missing) { nil }
        XCTAssertNil(absent)
        let repeated = try await images.image(missing) { throw WorldError.invalid("A confirmed missing model was prepared again") }
        XCTAssertNil(repeated)
    }

    func testCancellingOneSharedIconConsumerKeepsTheOtherResult() async throws {
        let images = ResourceIconImages()
        let key = ResourceIconImages.Key(identifier: "fixture:shared")
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Shared icon started")
        defer { gate.signal() }
        let first = Task {
            try await images.image(key) {
                started.fulfill()
                gate.wait()
                return RasterImage(width: 1, height: 1, pixels: [20, 40, 60, 255])
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let second = Task { try await images.image(key) { throw WorldError.invalid("The shared request ran twice") } }
        await Task.yield()
        first.cancel()
        gate.signal()
        do {
            _ = try await first.value
            XCTFail("The cancelled consumer received an image")
        } catch is CancellationError {}
        let surviving = try await second.value
        XCTAssertEqual(surviving?.width, 1)
    }

    func testCancelledSlotWaiterDoesNotStartAndTheNextRequestWakesOnCompletion() async throws {
        let images = ResourceIconImages(requestLimit: 1)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "Icon slot held")
        defer { gate.signal() }
        let first = Task {
            try await images.image(.init(identifier: "fixture:held")) {
                started.fulfill()
                gate.wait()
                return RasterImage(width: 1, height: 1, pixels: [20, 40, 60, 255])
            }
        }
        await fulfillment(of: [started], timeout: 5)
        let cancelled = Task { try await images.image(.init(identifier: "fixture:cancelled")) { throw WorldError.invalid("A cancelled request started") } }
        let next = Task {
            try await images.image(.init(identifier: "fixture:next")) { RasterImage(width: 2, height: 1, pixels: [20, 40, 60, 255, 20, 40, 60, 255]) }
        }
        await Task.yield()
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            XCTFail("The cancelled slot waiter completed")
        } catch is CancellationError {}
        gate.signal()
        _ = try await first.value
        let ready = try await next.value
        XCTAssertEqual(ready?.width, 2)
    }

    func testEveryCandleCakeUsesItsBlockModelInsteadOfAFlatTextureFallback() throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let identifiers = try BlockCatalog.shared.get().blocks.keys.filter { $0.hasSuffix("candle_cake") }.sorted()
        XCTAssertEqual(identifiers.count, 17)
        var colors: [[UInt8]] = []
        for id in identifiers {
            XCTAssertNil(models.itemVisuals[id])
            XCTAssertNil(materials.creativeCatalog?.blockItems?[id])
            let mesh = try XCTUnwrap(ResourcePreview.mesh(id, kind: "block", materials: materials, dataVersion: MinecraftTarget.dataVersion))
            XCTAssertGreaterThan(mesh.faces.count, 6)
            let icon = try XCTUnwrap(ResourcePreview.catalog(id, kind: "block", materials: materials, dataVersion: MinecraftTarget.dataVersion))
            XCTAssertEqual(icon.width, 64)
            XCTAssertEqual(icon.height, 64)
            XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] == 0 })
            XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] > 0 })
            if id == "minecraft:red_candle_cake" || id == "minecraft:blue_candle_cake" { colors.append(icon.pixels) }
        }
        XCTAssertEqual(colors.count, 2)
        if colors.count == 2 { XCTAssertTrue(colors[0] != colors[1]) }
    }

    func testChickenFoodAndCreatureKeepTheirOwnImagesAndWitherKeepsItsRegistryKind() throws {
        let materials = try TestResources.java1211Materials()
        let item = try XCTUnwrap(ResourcePreview.catalog("minecraft:chicken", kind: "item", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        let creature = try XCTUnwrap(
            ResourcePreview.catalog("minecraft:chicken", kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        XCTAssertEqual(item.pixels, try ResourcePreview.image("minecraft:chicken", materials: materials)?.pixels)
        XCTAssertNotEqual(item.pixels, creature.pixels)
        let mob = try XCTUnwrap(ResourcePreview.catalog("minecraft:wither", kind: "entity", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        let effect = try XCTUnwrap(ResourcePreview.catalog("minecraft:wither", kind: "effect", materials: materials, dataVersion: MinecraftTarget.dataVersion))
        XCTAssertNotEqual(mob.pixels, effect.pixels)
        for kind in ["block", "item", "entity", "effect"] {
            XCTAssertNil(try ResourcePreview.catalog("example:chicken", kind: kind, materials: materials, dataVersion: MinecraftTarget.dataVersion))
        }
    }

    func testChangingRegistryKindClearsThePreviousModelBeforeTheNewResultArrives() async throws {
        let materials = try TestResources.java1211Materials()
        let preview = CatalogPreview()
        await preview.load("minecraft:wither", kind: "entity", materials: materials, motion: false)
        XCTAssertFalse(preview.frames.isEmpty)
        XCTAssertTrue(preview.matches("minecraft:wither", kind: "entity", materials: materials))
        XCTAssertFalse(preview.matches("minecraft:wither", kind: "effect", materials: materials))
        XCTAssertFalse(preview.matches("minecraft:wither", kind: "entity", materials: nil))
        let replacing = Task { await preview.load("minecraft:wither", kind: "effect", materials: materials, motion: false) }
        await Task.yield()
        XCTAssertTrue(preview.frames.isEmpty)
        await replacing.value
        XCTAssertEqual(preview.frames.count, 1)
        XCTAssertFalse(preview.isModel)
        XCTAssertTrue(preview.matches("minecraft:wither", kind: "effect", materials: materials))
    }

    func testReadyPreviewIsReusedAndItsResolutionViewsAndIconChoiceStayDistinct() async throws {
        let materials = try TestResources.java1211Materials()
        let preview = CatalogPreview()
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, side: 64)
        let first = try XCTUnwrap(preview.frames.first)
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, side: 64)
        XCTAssertTrue(preview.frames.first === first)
        XCTAssertFalse(preview.running)
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, views: 4, side: 64)
        XCTAssertEqual(preview.frames.count, 4)
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, side: 128)
        XCTAssertEqual(preview.frames.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(preview.frames.first).height, first.height)
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, iconOnly: true, side: 128)
        XCTAssertEqual(preview.frames.count, 1)
        XCTAssertFalse(preview.isModel)
        let icon = try XCTUnwrap(preview.frames.first)
        await preview.load("minecraft:skeleton", kind: "entity", materials: materials, motion: false, iconOnly: true, side: 128)
        XCTAssertTrue(preview.frames.first === icon)
    }

    func testAllSelectedClientRegistryEntriesHaveRecognizableImagesOrExplicitInvisibleTypes() throws {
        let materials = try TestResources.java1211Materials()
        let manifest = try XCTUnwrap(WikiManifest.bundled(clientVersion: "1.21.1"))
        let invisible: Set<String> = ["minecraft:air", "minecraft:cave_air", "minecraft:void_air"]
        var totals: [String: Int] = [:]
        var missing: [String] = []
        for record in manifest.records {
            for kind in record.kinds {
                let kind = kind.rawValue
                guard ["block", "item", "entity", "effect"].contains(kind) else { continue }
                totals[kind, default: 0] += 1
                if invisible.contains(record.resourceID) { continue }
                do {
                    let image = try ResourcePreview.catalog(record.resourceID, kind: kind, materials: materials, dataVersion: MinecraftTarget.dataVersion)
                    let visible = image.map { value in stride(from: 3, to: value.pixels.count, by: 4).contains { value.pixels[$0] != 0 } } ?? false
                    if !visible {
                        let fallback = CatalogThumbnail.placeholder(record.resourceID, kind: kind)
                        if fallback.flatMap({ NSImage(systemSymbolName: $0, accessibilityDescription: nil) }) == nil {
                            missing.append(kind + " " + record.resourceID)
                        }
                    }
                } catch { missing.append(kind + " " + record.resourceID + " · " + error.localizedDescription) }
            }
        }
        print("RESOURCE_ICON_COVERAGE \(totals.sorted { $0.key < $1.key }) missing=\(missing.count)")
        XCTAssertTrue(missing.isEmpty, missing.joined(separator: ", "))
    }

    func testContentDependentTypesKeepAnHonestSymbolAndTheActualStackTakesPrecedence() async throws {
        let materials = try TestResources.java1211Materials()
        for id in ["minecraft:item", "minecraft:ominous_item_spawner"] {
            let empty = WorldEntity(
                id: id, position: .zero, yaw: 0, data: .compound(["id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])]))
            XCTAssertNil(try ResourcePreview.entity(empty, materials: materials))
            let symbol = try XCTUnwrap(CatalogThumbnail.placeholder(id, kind: "entity"))
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil))
            let data: NBT = .compound([
                "id": .string(id), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]),
                "item": .compound(["id": .string("minecraft:diamond"), "count": .int(12), "Foreign": .long(99)]),
            ])
            let filled = WorldEntity(id: id, position: .zero, yaw: 0, data: data)
            XCTAssertEqual(
                try ResourcePreview.entity(filled, materials: materials)?.pixels,
                try ResourcePreview.image("minecraft:diamond", materials: materials)?.pixels)
            XCTAssertEqual(filled.data, data)
        }
        let preview = CatalogPreview()
        await preview.load("minecraft:moving_piston", kind: "block", materials: materials, motion: false)
        XCTAssertFalse(preview.frames.isEmpty)
        XCTAssertFalse(preview.isModel)
        XCTAssertNil(ResourcePreview.typeSymbol("example:moving_piston", kind: "block"))
        XCTAssertNil(CatalogThumbnail.placeholder("example:item", kind: "entity"))
    }
}
