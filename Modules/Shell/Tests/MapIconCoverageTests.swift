import Analysis
import Assets
import CoreGraphics
import CoreText
import MapsCore
import Meshing
import Streaming
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest

@testable import Shell
@testable import WorldModel

final class MapIconCoverageTests: XCTestCase {
    func testAllSavedBoatVariantsHaveDistinctNativeItemMarkersWithoutLosingNamespaces() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        let woods = ["oak", "spruce", "birch", "jungle", "acacia", "dark_oak", "mangrove", "cherry", "bamboo"]
        var entities: [WorldEntity] = []
        var expected: [String] = []
        for kind in ["boat", "chest_boat"] {
            for wood in woods {
                let fields: NBT = .compound([
                    "id": .string("minecraft:" + kind), "Type": .string(wood), "Pos": .list(type: 6, [.double(4.25), .double(10), .double(4.75)]),
                    "Foreign": .long(42),
                ])
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fields])).first)
                let suffix = wood == "bamboo" ? (kind == "boat" ? "raft" : "chest_raft") : kind
                let texture = "item/" + wood + "_" + suffix
                XCTAssertEqual(EntityIcons.key(entity, models: models), "item|" + texture)
                let icon = try XCTUnwrap(EntityIcons.icon(entity, models: models), texture)
                XCTAssertGreaterThan(icon.pixels.filter { $0 != 0 }.count, 20)
                XCTAssertLessThanOrEqual(max(icon.width, icon.height), 26)
                entities.append(entity)
                expected.append("item|" + texture)
            }
        }
        let map = WorldMap(
            store: WorldStore(world: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)), materials: materials, height: .overworld
        ) { _ in }
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 95, z: 15)), projection: .top, mode: .surface, plane: 0)
        let (markers, images) = await map.markers(entities, geometry: geometry)
        XCTAssertEqual(markers.compactMap(\.icon), expected)
        XCTAssertEqual(images.count, 18)
        XCTAssertTrue(markers.allSatisfy { $0.entity?.data["Foreign"] == .long(42) })
        for (identifier, type) in [("example:boat", NBT.string("oak")), ("minecraft:boat", .string("example:wood")), ("minecraft:boat", .int(3))] {
            let entity = try XCTUnwrap(
                WorldEntity.read(
                    .list(type: 10, [.compound(["id": .string(identifier), "Type": type, "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])])
                ).first)
            XCTAssertNil(EntityIcons.key(entity, models: models))
            XCTAssertNil(EntityIcons.icon(entity, models: models))
        }
        await map.stop()
    }

    func testMinecartMarkersUseTheirItemTexturesAndKeepPackIconsAndNamespaces() async throws {
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        func entity(_ id: String) throws -> WorldEntity {
            try XCTUnwrap(
                WorldEntity.read(
                    .list(type: 10, [.compound(["id": .string(id), "Pos": .list(type: 6, [.double(4), .double(10), .double(4)]), "Foreign": .long(42)])])
                ).first)
        }
        let names = ["minecart", "chest_minecart", "hopper_minecart", "tnt_minecart", "furnace_minecart"]
        let entities = try names.map { try entity("minecraft:" + $0) }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let map = WorldMap(store: WorldStore(world: root), materials: materials, height: .overworld) { _ in }
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 95, z: 15)), projection: .top, mode: .surface, plane: 0)
        let (markers, images) = await map.markers(entities, geometry: geometry)
        XCTAssertEqual(markers.count, names.count)
        var gallery: [(String, EntityIcon)] = []
        for (name, marker) in zip(names, markers) {
            let key = try XCTUnwrap(marker.icon, name)
            let icon = try XCTUnwrap(images[key], name)
            XCTAssertEqual(key, "item|item/" + name)
            XCTAssertGreaterThan(icon.pixels.filter { $0 > 0 }.count, 20)
            XCTAssertLessThanOrEqual(max(icon.width, icon.height), 26)
            XCTAssertEqual(marker.entity?.data["Foreign"], .long(42))
            gallery.append((name, icon))
        }
        for id in ["example:chest_minecart", "minecraft:unknown_minecart"] {
            let value = try entity(id)
            XCTAssertNil(EntityIcons.key(value, models: models))
            XCTAssertNil(EntityIcons.icon(value, models: models))
        }
        var custom = models
        custom.icons["minecraft:chest_minecart"] = ObjectIcon(width: 1, height: 1, pixels: [20, 60, 200, 255], outlined: true)
        let chest = try entity("minecraft:chest_minecart")
        XCTAssertEqual(EntityIcons.key(chest, models: custom), "icon|minecraft:chest_minecart")
        XCTAssertEqual(EntityIcons.icon(chest, models: custom)?.pixels, [20, 60, 200, 255])
        if ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] != nil { try saveGallery(gallery) }
        await map.stop()
    }

    func testPortraitGalleryKeepsReadableFrontFaces() throws {
        let materials = try TestResources.materials()
        let models = try XCTUnwrap(materials.objects)
        let names = ["villager", "cat", "iron_golem", "donkey", "sheep", "player", "cow", "pig", "chicken", "zombie"]
        let width = names.count * 64
        let height = 96
        var pixels = Array(repeating: [UInt8(230), UInt8(234), UInt8(218), UInt8(255)], count: width * height).flatMap { $0 }
        for (index, name) in names.enumerated() {
            let entity = try XCTUnwrap(
                WorldEntity.read(
                    .list(type: 10, [.compound(["id": .string("minecraft:" + name), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)])])])
                ).first)
            let icon = try XCTUnwrap(EntityIcons.icon(entity, models: models), name)
            XCTAssertLessThanOrEqual(max(icon.width, icon.height), 30, name)
            XCTAssertGreaterThanOrEqual(max(icon.width, icon.height), 18, name)
            if ["villager", "cat", "iron_golem", "donkey", "cow"].contains(name) {
                XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] == 0 }, name)
            }
            XCTAssertTrue(stride(from: 3, to: icon.pixels.count, by: 4).contains { icon.pixels[$0] == 255 }, name)
            for y in 0..<icon.height {
                for x in 0..<icon.width {
                    for dy in 0..<2 {
                        for dx in 0..<2 {
                            let source = (x + y * icon.width) * 4
                            let target = (index * 64 + 8 + x * 2 + dx + (20 + y * 2 + dy) * width) * 4
                            if icon.pixels[source + 3] > 0 { pixels.replaceSubrange(target..<target + 4, with: icon.pixels[source..<source + 4]) }
                        }
                    }
                }
            }
        }
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try ExportImages.png(pixels, width: width, height: height).write(to: URL(fileURLWithPath: directory).appendingPathComponent("entity-portraits.png"))
        }
    }

    func testKnownCreaturesHaveIconsIncludingTheirBabyVariants() throws {
        let jar = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/minecraft/versions/1.21.1/1.21.1.jar")
        guard FileManager.default.fileExists(atPath: jar.path) else { throw XCTSkip("Minecraft resources are not installed") }
        let materials = try TestResources.java1211Materials()
        let models = try XCTUnwrap(materials.objects)
        var gallery: [(String, EntityIcon)] = []
        for kind in models.creatures.keys.sorted() {
            for baby in [false, true] {
                let node: NBT = .compound([
                    "id": .string("minecraft:" + kind), "Pos": .list(type: 6, [.double(0), .double(0), .double(0)]), "Age": .int(baby ? -24000 : 0),
                ])
                let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [node])).first)
                let icon = try XCTUnwrap(EntityIcons.icon(entity, models: models), "\(kind), baby=\(baby)")
                if !baby { gallery.append((kind, icon)) }
                guard case .compound(var fields) = node else { return XCTFail("Expected compound") }
                fields["Rotation"] = .list(type: 5, [.float(127), .float(-53)])
                let rotated = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
                XCTAssertEqual(icon, EntityIcons.icon(rotated, models: models), "\(kind), baby=\(baby)")
            }
        }
        try saveGallery(gallery)
    }

    private func saveGallery(_ icons: [(String, EntityIcon)]) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else {
            throw XCTSkip("Set STRUCTURA_INTERFACE_SNAPSHOTS to run this optional fixture scenario")
        }
        let columns = 8
        let cellWidth = 128
        let cellHeight = 96
        let width = columns * cellWidth
        let height = (icons.count + columns - 1) / columns * cellHeight
        var pixels = Array(repeating: [UInt8(230), UInt8(234), UInt8(218), UInt8(255)], count: width * height).flatMap { $0 }
        for (index, entry) in icons.enumerated() {
            let icon = entry.1
            let left = (index % columns) * cellWidth + (cellWidth - icon.width * 2) / 2
            let top = (index / columns) * cellHeight + 8
            for y in 0..<icon.height {
                for x in 0..<icon.width {
                    for dy in 0..<2 {
                        for dx in 0..<2 {
                            let source = (x + y * icon.width) * 4
                            let target = (left + x * 2 + dx + (top + y * 2 + dy) * width) * 4
                            if icon.pixels[source + 3] > 0 { pixels.replaceSubrange(target..<target + 4, with: icon.pixels[source..<source + 4]) }
                        }
                    }
                }
            }
        }
        pixels.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return }
            let font = CTFontCreateWithName("Menlo" as CFString, 10, nil)
            for (index, entry) in icons.enumerated() {
                let text = NSAttributedString(string: entry.0, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                let line = CTLineCreateWithAttributedString(text)
                let length = CTLineGetTypographicBounds(line, nil, nil, nil)
                context.textPosition = CGPoint(
                    x: Double(index % columns * cellWidth) + (Double(cellWidth) - length) / 2, y: Double(height - (index / columns + 1) * cellHeight + 14))
                CTLineDraw(line, context)
            }
        }
        try ExportImages.png(pixels, width: width, height: height).write(to: URL(fileURLWithPath: directory).appendingPathComponent("entity-heads-all.png"))
    }
}
