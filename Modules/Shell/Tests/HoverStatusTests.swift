import AppKit
import Assets
import Concurrency
import CoreText
import DataUI
import Document
import Formats
import Inspection
import MapsCore
import Meshing
import PixelUI
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class HoverStatusTests: XCTestCase {
    func testNarrowCaptionsKeepHealthDepthEffectsAndEquipmentWithVisibleOverflow() async throws {
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        let materials = try TestResources.java1211Materials()
        let art = try await NativeCommandTestImages.load().images
        let statuses = samples(guide: materials.guide)
        for status in statuses {
            for width in [CGFloat(176), 304, 480] {
                let layout = EntityStatusLayout(status, width: width)
                XCTAssertLessThanOrEqual(layout.height, 44)
                if !status.effects.isEmpty { XCTAssertGreaterThan(layout.effects, 0) }
                if !status.equipment.isEmpty { XCTAssertGreaterThan(layout.equipment, 0) }
                let host = NSHostingView(
                    rootView: EntityStatusCard(status: status, materials: materials, selected: false, availableWidth: width)
                        .environment(\.actionIconImages, art).hoverHints())
                host.frame = CGRect(x: 0, y: 0, width: width, height: layout.height)
                host.layoutSubtreeIfNeeded()
                await Task.yield()
                host.layoutSubtreeIfNeeded()
                let hints = targets(host).filter { !$0.visibleRect.isEmpty }
                XCTAssertEqual(hints.filter { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }.count, status.health == nil ? 0 : 1, status.name)
                if let depth = status.belowSurface { XCTAssertTrue(hints.contains { $0.accessibilityHelp() == "\(depth) blocks below surface" }) }
                for hint in hints {
                    let rect = hint.convert(hint.bounds, to: host)
                    let context =
                        "\(status.name) @\(width), hint=\(hint.accessibilityHelp() ?? ""), rect=\(rect), name=\(layout.nameWidth), health=\(layout.healthWidth), inline=\(layout.inline)"
                    XCTAssertGreaterThanOrEqual(rect.minX, -0.5, context)
                    XCTAssertLessThanOrEqual(rect.maxX, width + 0.5, context)
                    XCTAssertGreaterThanOrEqual(rect.minY, -0.5, status.name)
                    XCTAssertLessThanOrEqual(rect.maxY, layout.height + 0.5, status.name)
                }
            }
        }
        for dark in [false, true] {
            let gallery = VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(statuses.enumerated()), id: \.offset) { _, status in
                    HStack(alignment: .top, spacing: 16) {
                        EntityStatusCard(status: status, materials: materials, selected: false, availableWidth: 304)
                        TargetInspectorContent(name: status.name, image: nil, status: status, facts: [], materials: materials)
                    }.frame(height: 72, alignment: .topLeading)
                }
            }.padding(16).background(dark ? Color(red: 0.08, green: 0.12, blue: 0.16) : Color(red: 0.80, green: 0.88, blue: 0.92))
                .environment(\.actionIconImages, art).hoverHints()
            let host = NSHostingView(rootView: gallery)
            host.frame = CGRect(x: 0, y: 0, width: 576, height: 524)
            let window = NSWindow(contentRect: host.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer {
                window.contentView = nil
                window.close()
            }
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(150))
            host.layoutSubtreeIfNeeded()
            try snapshot(host, name: "hover-status-" + (dark ? "dark" : "light"))
        }
    }

    func testSceneCaptionsAvoidTheWholeProjectedModelAndTheNeighboringCaption() throws {
        let size = CGSize(width: 1040, height: 480)
        let bounds = CGRect(origin: .zero, size: size)
        let camera = CameraSnapshot(position: SIMD3(0, 1, -7), forward: SIMD3(0, 0, 1), aspect: Float(size.width / size.height), inputAt: nil)
        let box = OutlineBox(lower: SIMD3(-0.5, 0, -0.5), upper: SIMD3(0.5, 2, 0.5))
        let target = try XCTUnwrap(SceneTargetLabelLayout.project(box, camera: camera, size: size))
        let status = try XCTUnwrap(samples(guide: nil).dropFirst().first)
        let controls = CGRect(x: 792, y: 0, width: 240, height: 232)
        let first = try XCTUnwrap(EntityStatusPlacement.frame(target: target, status: status, in: bounds, excluding: [controls]))
        let neighbor = target.offsetBy(dx: 90, dy: 10)
        let second = try XCTUnwrap(EntityStatusPlacement.frame(target: neighbor, status: status, in: bounds, excluding: [controls, target, first]))
        for rect in [first, second] {
            XCTAssertTrue(bounds.contains(rect))
            XCTAssertFalse(rect.intersects(controls))
            XCTAssertFalse(rect.intersects(target))
        }
        XCTAssertFalse(second.intersects(neighbor))
        XCTAssertFalse(first.intersects(second))
    }

    func testMapNamesReserveMarkersControlsAndEarlierNamesInsteadOfDrawingThroughThem() throws {
        let size = CGSize(width: 320, height: 240)
        let bounds = CGRect(origin: .zero, size: size)
        let controls = CGRect(x: 220, y: 0, width: 100, height: 40)
        let markers = [CGRect(x: 122, y: 102, width: 28, height: 28), CGRect(x: 162, y: 122, width: 28, height: 28)]
        var layout = MapMarkerLayout.NameLayout(size: size)
        for rect in [controls] + markers { layout.reserve(rect) }
        var names: [CGRect] = []
        for marker in markers {
            if let rect = layout.place(at: CGPoint(x: marker.midX, y: marker.midY), textSize: CGSize(width: 96, height: 14)) {
                XCTAssertTrue(bounds.contains(rect))
                XCTAssertFalse(([controls] + markers + names).contains { $0.intersects(rect) })
                names.append(rect)
            }
        }
        XCTAssertEqual(names.count, 2)
        var blocked = MapMarkerLayout.NameLayout(size: size)
        blocked.reserve(bounds)
        XCTAssertNil(blocked.place(at: CGPoint(x: 160, y: 120), textSize: CGSize(width: 96, height: 14)))
    }

    func testHoverSwitchesSavedFactsAndClearsTheOldEffectWithoutWorldReadsOrHistoryChanges() async throws {
        let a = entity(
            "skeleton", x: 2.5,
            fields: [
                "UUID": .ints([1, 2, 3, 4]), "Health": .float(6), "equipment": .compound(["mainhand": stack("bow")]),
                "active_effects": .list(type: 10, [effect("poison")]), "Foreign": .long(99),
            ])
        let b = entity("cow", x: 7.5, fields: ["UUID": .ints([1, 2, 3, 5]), "Health": .float(17)])
        let reads = HoverStatusReadCounter()
        let source = DocumentSource(
            column: ChunkColumn(address: .init(x: 0, z: 0), dataVersion: 3955, sections: [:], sourceBytes: 0, fingerprint: 0, entities: [a, b]),
            digest: Data([1]))
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/hover-status")) { address in
            await reads.record()
            return address == source.column.address ? source : nil
        }
        let session = DocumentSession(options: try LaunchOptions([]))
        let inspection = session.inspection
        inspection.connect(document)
        let bytes = try NBTWriter.encode(a.data)
        for target in [a, b, a] {
            inspection.update(BlockRay(origin: target.position + SIMD3(0, 4, 0), direction: SIMD3(0, -1, 0)))
            await inspection.waitUntilIdle()
            XCTAssertEqual(inspection.entity, target)
            let status = session.preparedEntityStatus(target)
            XCTAssertEqual(status.health, target.data["Health"]?.number)
            XCTAssertEqual(status.equipment.count, target == a ? 1 : 0)
            XCTAssertEqual(status.effects.count, target == a ? 1 : 0)
            XCTAssertNil(inspection.highlightedEffect)
            inspection.highlightedEffect = status.effects.first
        }
        let before = await reads.count
        for _ in 0..<24 { _ = session.preparedEntityStatus(b) }
        let after = await reads.count
        let history = await document.history()
        let revision = await document.revision
        XCTAssertEqual(after, before)
        XCTAssertTrue(history.entries.isEmpty)
        XCTAssertEqual(revision, 0)
        XCTAssertEqual(try NBTWriter.encode(a.data), bytes)
        inspection.clear()
        XCTAssertNil(inspection.entityStatus)
        XCTAssertNil(inspection.highlightedEffect)
        await session.shutdown()
    }

    func testStatusDepthRequiresKnownExactSurfaceAndMapHoverUsesCurrentMarkers() throws {
        let entity = entity("skeleton", x: 0.5, fields: ["Health": .float(7)])
        let session = DocumentSession(options: try LaunchOptions([]))
        let geometry = MapGeometry(bounds: .init(.zero, .init(x: 15, y: 15, z: 15)), projection: .top, mode: .surface, plane: 0)
        let surface = MapFrame(
            origin: .init(x: 0, z: 0), width: 16, pixels: Data(count: 16 * 16 * 4), loaded: 1, total: 1, geometry: geometry,
            depths: [Int32](repeating: 3, count: 256), terrainHeights: [Int32](repeating: 12, count: 256))
        XCTAssertEqual(session.preparedEntityStatus(entity, surface: surface).belowSurface, 12)
        let unknown = MapFrame(
            origin: surface.origin, width: 16, pixels: surface.pixels, loaded: 0, total: 1, geometry: geometry, depths: [Int32](repeating: -1, count: 256))
        XCTAssertNil(session.preparedEntityStatus(entity, surface: unknown).belowSurface)
        let point = CGPoint(x: 80, y: 80)
        let marker = MapMarkerLayout.Marker(entity: .init(name: "Skeleton", position: .init(x: 0, y: 1, z: 2), entity: entity), point: point)
        XCTAssertEqual(MapMarkerLayout.hit(point, markers: [marker], icons: true)?.entity, entity)
        XCTAssertNil(MapMarkerLayout.hit(point, markers: [], icons: true))
        XCTAssertNil(MapMarkerLayout.hit(CGPoint(x: 120, y: 80), markers: [marker], icons: true))
    }

    func testPendingAndClearedPreviewReleaseTheAttachedModelBeforeAnotherTargetIsReady() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:enderman")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let preview = CursorPreview()
        let first = try XCTUnwrap(try WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        let materials = try XCTUnwrap(editing.exportMaterials)
        preview.update(.init(selection: .init(.zero, .zero), entity: first), revision: 0, document: editing.document, materials: materials)
        await preview.waitUntilIdle()
        XCTAssertNotNil(preview.model)
        let canvas = TargetModelCanvas()
        canvas.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        let window = NSWindow(contentRect: canvas.bounds, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = canvas
        defer {
            window.contentView = nil
            window.close()
        }
        for _ in 0..<100 where canvas.ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(canvas.ready)
        let other = entity("cow", fields: ["Health": .float(12)])
        preview.update(.init(selection: .init(.zero, .zero), entity: other), revision: 0, document: editing.document, materials: materials)
        XCTAssertTrue(preview.running)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        XCTAssertNil(canvas.ready)
        await preview.waitUntilIdle()
        canvas.update(session: session, preview: preview, reduceMotion: true)
        for _ in 0..<100 where canvas.ready == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertNotNil(canvas.ready)
        preview.clear()
        canvas.update(session: session, preview: preview, reduceMotion: true)
        XCTAssertNil(canvas.ready)
        await session.shutdown()
    }

    func testRetiredPreparationCannotClearItsReattachedReplacement() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:enderman")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let preview = CursorPreview()
        let issues = IssueLog(directory: nil)
        let entity = try XCTUnwrap(try WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        preview.issues = issues
        preview.update(
            .init(selection: .init(.zero, .zero), entity: entity), revision: 0, document: editing.document, materials: try XCTUnwrap(editing.exportMaterials))
        await preview.waitUntilIdle()
        XCTAssertNotNil(preview.model)
        let blocked = expectation(description: "Graphics worker held")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let holding = Task {
            try await WorkPool.graphics.run {
                blocked.fulfill()
                guard release.wait(timeout: .now() + 5) == .success else { throw WorldError.invalid("Graphics worker was not released") }
            }
        }
        await fulfillment(of: [blocked], timeout: 5)
        let canvas = TargetModelCanvas()
        canvas.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        XCTAssertFalse(window.isVisible)
        window.contentView = canvas
        let retired = try XCTUnwrap(canvas.preparation)
        window.contentView = nil
        window.contentView = canvas
        let replacement = try XCTUnwrap(canvas.preparation)
        await retired.value
        XCTAssertNotNil(canvas.preparation, "Retiring the first attachment must preserve the pending replacement")
        XCTAssertFalse(replacement.isCancelled)
        window.contentView = nil
        XCTAssertTrue(replacement.isCancelled, "Detaching must still cancel the replacement preparation")
        release.signal()
        try await holding.value
        await replacement.value
        XCTAssertNil(canvas.ready)
        XCTAssertTrue(issues.issues.isEmpty)
        XCTAssertTrue(preview.message.isEmpty)
        window.contentView = canvas
        let current = try XCTUnwrap(canvas.preparation)
        await current.value
        XCTAssertNotNil(canvas.ready)
        XCTAssertNotNil(preview.model)
        XCTAssertTrue(issues.issues.isEmpty)
        window.contentView = nil
        await session.shutdown()
    }

    func testRendererRetirementDoesNotReportCancellationAsPreviewFailure() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:enderman")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let preview = CursorPreview()
        let issues = IssueLog(directory: nil)
        let entity = try XCTUnwrap(try WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        preview.issues = issues
        preview.update(
            .init(selection: .init(.zero, .zero), entity: entity), revision: 0, document: editing.document, materials: try XCTUnwrap(editing.exportMaterials))
        await preview.waitUntilIdle()
        let renderer = try XCTUnwrap(session.renderer)
        await renderer.finish()
        let canvas = TargetModelCanvas()
        canvas.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        canvas.update(session: session, preview: preview, reduceMotion: true)
        let window = NSWindow(contentRect: canvas.bounds, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        defer {
            window.contentView = nil
            window.close()
        }
        XCTAssertFalse(window.isVisible)
        window.contentView = canvas
        let preparation = try XCTUnwrap(canvas.preparation)
        await preparation.value
        XCTAssertNil(canvas.ready)
        XCTAssertNil(canvas.preparation)
        XCTAssertTrue(preview.message.isEmpty)
        XCTAssertTrue(issues.issues.isEmpty)
        XCTAssertNotNil(preview.model)
        window.contentView = nil
        await session.shutdown()
    }

    private func samples(guide: ResourceGuide?) -> [EntityStatus] {
        let health: [String: NBT] = [
            "Health": .float(20), "attributes": .list(type: 10, [.compound(["id": .string("minecraft:max_health"), "base": .double(20)])]),
        ]
        var skeleton = health
        skeleton["Health"] = .float(7)
        skeleton["equipment"] = .compound(["mainhand": stack("bow"), "head": stack("iron_helmet")])
        skeleton["active_effects"] = .list(type: 10, [effect("poison"), effect("speed")])
        var dense = skeleton
        dense["Fire"] = .short(20)
        dense["NoAI"] = .byte(1)
        dense["equipment"] = .compound([
            "mainhand": stack("bow"), "offhand": stack("shield"), "head": stack("iron_helmet"),
            "chest": stack("iron_chestplate"), "legs": stack("iron_leggings"), "feet": stack("iron_boots"),
        ])
        dense["active_effects"] = .list(type: 10, ["poison", "speed", "wither", "slowness", "regeneration", "strength"].map(effect))
        let player: [String: NBT] = [
            "Health": .float(17), "playerGameType": .int(1), "SelectedItemSlot": .int(0),
            "Inventory": .list(
                type: 10,
                [
                    .compound(["Slot": .byte(0), "id": .string("minecraft:diamond_sword"), "Count": .byte(1)]),
                    .compound(["Slot": .byte(103), "id": .string("minecraft:iron_helmet"), "Count": .byte(1)]),
                ]),
        ]
        let values: [(WorldEntity, String, Int?)] = [
            (entity("cow", fields: health), "Cow", nil), (entity("skeleton", fields: skeleton), "Skeleton", nil),
            (entity("skeleton", fields: dense), "Northern gate sentinel", nil), (entity("skeleton", fields: skeleton), "Skeleton", 12),
            (entity("player", fields: player), "Saved player", nil),
            (WorldEntity(id: "workshop:cloud_sheep", position: .zero, yaw: 0, data: .compound(["Foreign": .long(99)])), "Cloud sheep", nil),
        ]
        return values.map { EntityStatus(entity: $0.0, name: $0.1, guide: guide, belowSurface: $0.2) }
    }

    private func entity(_ kind: String, x: Double = 0.5, fields: [String: NBT]) -> WorldEntity {
        var data = fields
        data["id"] = .string("minecraft:" + kind)
        data["Pos"] = .list(type: 6, [.double(x), .double(1), .double(2.5)])
        return WorldEntity(id: "minecraft:" + kind, position: SIMD3(x, 1, 2.5), yaw: 0, data: .compound(data))
    }
    private func stack(_ id: String) -> NBT { .compound(["id": .string("minecraft:" + id), "count": .int(1)]) }
    private func effect(_ id: String) -> NBT { .compound(["id": .string("minecraft:" + id), "amplifier": .byte(1), "duration": .int(400)]) }
    private func targets(_ view: NSView) -> [HoverHintTarget] { (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets) }
    private func snapshot(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}

private actor HoverStatusReadCounter {
    private(set) var count = 0
    func record() { count += 1 }
}
