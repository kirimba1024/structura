import Analysis
import AppKit
import Assets
import Concurrency
import DataUI
import Formats
import MapsCore
import Meshing
import Metal
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import Shell

@MainActor final class UI30PresentationTests: XCTestCase {
    func testDenseSavedTargetAndUnknownTypeKeepTheMiniInspectorWithinItsBudget() async throws {
        let materials = try TestResources.java1211Materials()
        let art = try await NativeCommandTestImages.load().images
        let fields: [String: NBT] = [
            "id": .string("minecraft:skeleton"), "Pos": .list(type: 6, [.double(0.5), .double(1), .double(0.5)]),
            "Health": .float(17.5), "attributes": .list(type: 10, [.compound(["id": .string("minecraft:generic.max_health"), "base": .double(40)])]),
            "equipment": .compound([
                "mainhand": .compound(["id": .string("minecraft:bow"), "count": .int(1)]),
                "head": .compound(["id": .string("minecraft:iron_helmet"), "count": .int(1)]),
            ]),
            "active_effects": .list(
                type: 10,
                [
                    .compound(["id": .string("minecraft:poison"), "amplifier": .byte(1), "duration": .int(200)]),
                    .compound(["id": .string("minecraft:speed"), "amplifier": .byte(2), "duration": .int(600)]),
                ]),
        ]
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [.compound(fields)])).first)
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 0, y: 15, z: 0)), projection: .top, mode: .surface, plane: 0)
        let surface = MapFrame(
            origin: .init(x: 0, z: 0), width: 1, pixels: Data([255, 255, 255, 255]), loaded: 1, total: 1, geometry: geometry, depths: [3], terrainHeights: [12])
        let depth = MapMarkerLayout.heightBelowSurface(.init(name: "Skeleton", position: .init(x: 0, y: 1, z: 0), entity: entity), frame: surface)
        XCTAssertEqual(depth, 12)
        let status = EntityStatus(entity: entity, name: "Skeleton sentinel of the old northern gate", guide: materials.guide, belowSurface: depth)
        XCTAssertEqual(status.health, 17.5)
        XCTAssertEqual(status.maximumHealth, 40)
        XCTAssertEqual(status.equipment.count, 2)
        let mesh = try SurfaceMesh.build(entity: EntityTransform.aligned(entity), materials: materials)
        let model = try SelectionModel.build(mesh, materials: materials)
        let device = try XCTUnwrap(MTLCreateSystemDefaultDevice())
        let renderer = try MetalRenderer(device: device, materials: materials, openedAt: 0)
        let ready = try await renderer.prepareModel(model)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb, width: 128, height: 128, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let orbit = ModelOrbit()
        let frame = ModelFrame(
            texture: target, eye: orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: 1, projectionTangent: CameraSnapshot.tangent),
            center: model.center, aspect: 1, animatedTextures: false, animatedEntities: false, time: 0, transparentBackground: true)
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            Task {
                let accepted = await renderer.drawModel(frame, model: ready, onFailure: { XCTFail($0) }) { done.resume() }
                XCTAssertTrue(accepted)
            }
        }
        let image = try capture(target)
        await renderer.finish()
        let unknown = EntityStatus(
            entity: WorldEntity(id: "workshop:cloud_sheep", position: .zero, yaw: 0, data: .compound(["Health": .float(40)])), name: "Cloud sheep")
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1480, height: 900)] {
            for dark in [false, true] {
                let content = TargetInspectorContent(
                    name: status.name, image: nil, status: status, facts: [], materials: materials,
                    model: AnyView(Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()))
                let card = NSHostingView(rootView: content.environment(\.actionIconImages, art).hoverHints())
                card.frame = CGRect(x: 0, y: 0, width: 224, height: 72)
                card.layoutSubtreeIfNeeded()
                XCTAssertLessThanOrEqual(card.fittingSize.height, 72.5)
                XCTAssertLessThanOrEqual(card.fittingSize.width, 224.5)
                let root = ZStack(alignment: .topTrailing) {
                    (dark ? Color(red: 0.10, green: 0.13, blue: 0.18) : Color(red: 0.72, green: 0.84, blue: 0.90))
                    VStack(alignment: .trailing, spacing: 4) {
                        Text("X 0.5 · Y 1 · Z 0.5").font(Appearance.note)
                        content
                        TargetInspectorContent(name: unknown.name, image: nil, status: unknown, facts: [], materials: materials)
                    }.padding(.top, 128).padding(.trailing, 328)
                }.environment(\.actionIconImages, art).hoverHints()
                let host = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
                host.frame = CGRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(180))
                host.layoutSubtreeIfNeeded()
                try save(host, name: "target-dense-\(Int(size.width))-\(dark ? "dark" : "light")")
            }
        }
        let small = NSHostingView(rootView: TargetInspectorContent(name: unknown.name, image: nil, status: unknown, facts: [], materials: materials))
        small.frame = CGRect(x: 0, y: 0, width: 224, height: 72)
        small.layoutSubtreeIfNeeded()
        XCTAssertLessThan(small.fittingSize.height, 52)
        XCTAssertNil(unknown.maximumHealth)
        XCTAssertTrue(unknown.name.contains("workshop:cloud_sheep"))
        XCTAssertEqual(entity.data, .compound(fields))
    }

    func testFinalWikiResourcePreviewsDistinguishModelsFromTypeSymbolsAndUseTheVisibleArea() async throws {
        let materials = try TestResources.java1211Materials()
        let art = try await NativeCommandTestImages.load().images
        let cases = [
            ("raw_gold", "item", true), ("bone", "item", true), ("red_candle_cake", "block", true), ("moving_piston", "block", false),
            ("skeleton", "entity", true), ("ender_dragon", "entity", true), ("boat", "entity", true), ("breeze_wind_charge", "entity", false),
            ("item", "entity", false), ("ominous_item_spawner", "entity", false), ("wither", "effect", false), ("wither", "entity", true),
        ]
        let entries = try cases.map { try XCTUnwrap(materials.guide?.entry("minecraft:" + $0.0)) }
        let previews = cases.map { _ in CatalogPreview() }
        func ready(_ index: Int) -> Bool {
            let preview = previews[index]
            return !preview.running
                && (cases[index].1 == "effect" ? preview.identifier == nil : preview.matches(entries[index].id, kind: cases[index].1, materials: materials))
        }
        let host = NSHostingView(rootView: AnyView(Color.clear))
        host.frame = CGRect(x: 0, y: 0, width: 560, height: 568)
        let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        for (index, preview) in previews.enumerated() {
            host.rootView = AnyView(
                ResourceReferencePreview(entry: entries[index], materials: materials, preview: preview, kind: cases[index].1)
                    .id(index).environment(\.actionIconImages, art).hoverHints())
            for _ in 0..<100 {
                host.layoutSubtreeIfNeeded()
                if ready(index) { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard ready(index) else {
                return XCTFail("Wiki preview did not finish: " + cases[index].0)
            }
        }
        let root = VStack(spacing: 12) {
            ForEach(0..<4, id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(0..<3, id: \.self) { column in
                        let index = row * 3 + column
                        VStack(spacing: 4) {
                            Text(entries[index].name + " · " + cases[index].1).font(Appearance.note).lineLimit(1)
                            ResourceReferencePreview(entry: entries[index], materials: materials, preview: previews[index], kind: cases[index].1)
                        }.frame(width: 168, height: 118).padding(4).background(Appearance.paper)
                    }
                }
            }
        }.padding(8).foregroundStyle(Appearance.ink).background(Appearance.paper).environment(\.actionIconImages, art).hoverHints()
        host.rootView = AnyView(root.frame(width: 560, height: 568))
        host.layoutSubtreeIfNeeded()
        for _ in 0..<100 {
            host.layoutSubtreeIfNeeded()
            if cases.indices.allSatisfy(ready) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        for (index, preview) in previews.enumerated() {
            let name = cases[index].0
            XCTAssertFalse(preview.running, name)
            XCTAssertTrue(ready(index), name)
            if cases[index].1 == "effect" {
                XCTAssertNil(preview.identifier, name)
                XCTAssertTrue(preview.frames.isEmpty, name)
            }
            XCTAssertEqual(preview.isModel, cases[index].2, name)
            if cases[index].2 {
                XCTAssertTrue([1, 72].contains(preview.frames.count), name)
                XCTAssertEqual(Set(preview.frames.map { "\($0.width)×\($0.height)" }).count, 1, name)
                let image = try XCTUnwrap(preview.frames.first, name)
                var minX = image.width
                var minY = image.height
                var maxX = -1
                var maxY = -1
                for frame in preview.frames {
                    let pixels = try XCTUnwrap(frame.dataProvider?.data) as Data
                    for y in 0..<frame.height {
                        for x in 0..<frame.width where pixels[(x + y * frame.width) * 4 + 3] != 0 {
                            minX = min(minX, x)
                            minY = min(minY, y)
                            maxX = max(maxX, x)
                            maxY = max(maxY, y)
                        }
                    }
                }
                XCTAssertGreaterThanOrEqual(max(maxX - minX + 1, maxY - minY + 1), Int(Double(max(image.width, image.height)) * 0.8), name)
                XCTAssertGreaterThanOrEqual(minX, 3, name)
                XCTAssertGreaterThanOrEqual(minY, 3, name)
                XCTAssertLessThan(maxX, image.width - 3, name)
                XCTAssertLessThan(maxY, image.height - 3, name)
            } else {
                XCTAssertLessThanOrEqual(preview.frames.count, 1, name)
            }
        }
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        try save(host, name: "resource-models-and-type-symbols")
    }

    func testMapTypeListAndCompletedStatusUseCompactContentWithoutEmptyRows() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let art = try await NativeCommandTestImages.load().images
        let progress = LoadingProgress(name: "Terrain", step: .init(title: "Reading", total: 2048), at: 10)
        progress.update(.init(title: "Meshing", completed: 2048, total: 2048), at: 22)
        progress.update(.init(title: "Upload", completed: 2048, total: 2048), at: 52)
        progress.finish(.completed, at: 54.75)
        for name in ["filter-empty", "filter-selected", "status-saved", "status-terrain"] {
            let view: AnyView
            let width: CGFloat
            let maximum: CGFloat
            if name.hasPrefix("filter") {
                if name == "filter-selected" {
                    for id in ["minecraft:boat", "minecraft:skeleton", "workshop:very_long_saved_creature_type"] { session.maps.entityFilter.add(id) }
                }
                view = AnyView(MapEntityFilterPanel(session: session))
                width = 244
                maximum = name == "filter-empty" ? 52 : 152
            } else {
                let terrain = name == "status-terrain"
                view = AnyView(
                    LoadingDetailsPanel(
                        title: terrain ? "Terrain ready" : "Saved", messages: terrain ? ["Terrain ready", "Prepared 2,048 columns"] : ["Saved", "Saved"],
                        progress: terrain ? progress.snapshot : nil, now: 90, close: {}))
                width = 344
                maximum = terrain ? 220 : 80
            }
            let host = NSHostingView(rootView: view.font(Appearance.body).environment(\.actionIconImages, art).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: width, height: 360)
            let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            try await Task.sleep(for: .milliseconds(180))
            host.layoutSubtreeIfNeeded()
            let height = host.fittingSize.height
            XCTAssertGreaterThan(height, 28, name)
            XCTAssertLessThanOrEqual(height, maximum, name)
            window.setContentSize(CGSize(width: width, height: height))
            host.layoutSubtreeIfNeeded()
            try save(host, name: name)
            window.contentView = nil
            window.close()
        }
        await session.shutdown()
    }

    private func capture(_ texture: any MTLTexture) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
        texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(
            CGImage(
                width: texture.width, height: texture.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: texture.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little), provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent))
    }

    private func save(_ host: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}
