import AppKit
import Assets
import DataUI
import Diagnostics
import Document
import Formats
import MapsCore
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import TestSupport
import WorldModel
import XCTest

@testable import Shell

@MainActor final class EntityStatusUITests: XCTestCase {
    func testEveryNewNativeCreatureHasHealthInTheSharedStatusCard() throws {
        let guide = try XCTUnwrap(TestResources.java1211Materials().guide)
        let creatures = guide.entries.filter { $0.kinds.contains("entity") && CreatureFamily.isCreature($0.id) }
        XCTAssertGreaterThan(creatures.count, 70)
        for entry in creatures {
            let value = try IndividualTemplate.create(kind: .entity, identifier: entry.id, dataVersion: 3955).clipboard()
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, value.entities ?? [])).first)
            let status = EntityStatus(entity: entity, name: entry.name, guide: guide)
            XCTAssertGreaterThan(try XCTUnwrap(status.health, entry.id), 0, entry.id)
            XCTAssertEqual(entity.data["Health"]?.number, status.health, entry.id)
        }
    }

    func testSelectedCaptionStaysAnchoredWhilePointingAtBlocksPaintingAndFlying() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        session.choosePointerTool(.select)
        session.input.prefersLook = false
        editing.select(entity)
        await editing.waitForSelection()
        session.maps.shown = false
        session.camera.position = entity.position + SIMD3(0, 1, -7)
        session.camera.yaw = 0
        session.camera.pitch = 0
        func caption(_ phase: String) throws -> CGRect {
            let view = SceneTargetLabels(session: session, editing: editing)
            let caption = try XCTUnwrap(view.captions(size: CGSize(width: 1400, height: 900)).first { $0.selected }, phase)
            XCTAssertEqual(caption.presentation, .selectedSceneCaption, phase)
            return caption.rect
        }
        let original = try caption("Before block hover")
        for point in [SIMD3<Double>(0.5, 8, 0.5), SIMD3(3.5, 8, 3.5), SIMD3(7.5, 8, 7.5)] {
            session.inspection.update(BlockRay(origin: point, direction: SIMD3(0, -1, 0)), entities: false)
            await session.inspection.waitUntilIdle()
            XCTAssertNotNil(session.inspection.block)
            let rect = try caption("Hover at \(point)")
            XCTAssertEqual(rect, original)
        }
        editing.choosePointerTool(.paint, keepingSelection: true)
        let painting = try caption("Paint with retained selection")
        XCTAssertEqual(painting, original)
        session.input.prefersLook = true
        let flying = try caption("Fly")
        XCTAssertEqual(flying, original)
        XCTAssertEqual(editing.selectedEntity?.data, entity.data)
        await session.shutdown()
    }

    func testSelectedSceneCaptionFitsALargerNameAndHeartInItsMeasuredFrame() async throws {
        let entity = WorldEntity(
            id: "minecraft:sheep", position: .zero, yaw: 0,
            data: .compound([
                "Health": .float(28),
                "attributes": .list(type: 10, [.compound(["id": .string("minecraft:max_health"), "base": .double(40)])]),
            ]))
        let status = EntityStatus(entity: entity, name: String(repeating: "A very long sheep name ", count: 8))
        let sprite = try XCTUnwrap(PixelImage.rgba(Data([255, 0, 0, 255]), width: 1, height: 1))
        var images = ActionIconImages()
        images.compact["heart.fill"] = sprite
        images.regular["heart.fill"] = sprite
        let anchor = CGPoint(x: 62, y: 72)

        func render(_ presentation: EntityStatusCard.Presentation) async throws -> (nameHeight: CGFloat, heartWidth: CGFloat) {
            let placement = SceneTargetLabelLayout.place(anchor, status: status, width: 144, presentation: presentation)
            XCTAssertEqual(placement.nameRect.midX, anchor.x)
            XCTAssertEqual(placement.nameRect.maxY, anchor.y - SceneTargetLabelLayout.gap)
            let card = EntityStatusCard(status: status, materials: nil, selected: true, availableWidth: placement.rect.width, presentation: presentation)
            let host = NSHostingView(rootView: card.environment(\.actionIconImages, images).hoverHints().background(.black))
            host.frame = CGRect(origin: .zero, size: placement.rect.size)
            await waitForLayout(host, when: { self.targets(host).count == 2 })
            let hints = targets(host)
            let name = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Saved entity details\n") == true })
            let health = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Health\n14 hearts · 28 / 40 HP") == true })
            let nameRect = name.convert(name.bounds, to: host)
            let healthRect = health.convert(health.bounds, to: host)
            XCTAssertEqual(nameRect.width, placement.nameRect.width, accuracy: 0.5)
            XCTAssertLessThanOrEqual(nameRect.maxX, healthRect.minX)
            XCTAssertTrue(host.bounds.contains(healthRect))

            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let redColumns = (0..<bitmap.pixelsWide).filter { x in
                (0..<bitmap.pixelsHigh).contains { y in
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { return false }
                    return color.redComponent > 0.8 && color.greenComponent < 0.2 && color.blueComponent < 0.2
                }
            }
            return (nameRect.height, CGFloat(redColumns.count) * host.bounds.width / CGFloat(bitmap.pixelsWide))
        }

        let compact = try await render(.caption)
        let selected = try await render(.selectedSceneCaption)
        XCTAssertGreaterThan(selected.nameHeight, compact.nameHeight)
        XCTAssertEqual(compact.heartWidth, 16, accuracy: 1)
        XCTAssertEqual(selected.heartWidth, 18, accuracy: 1)
    }

    func testTheSamePreparedEntityUsesTheSameHealthInSceneAndMapWithoutChangingHistoryOrFile() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var fields) = try XCTUnwrap(value.entities?.first) else { return XCTFail("Expected entity") }
        fields["Health"] = .float(40)
        fields["CustomName"] = .string(#"{"text":"Status Cow"}"#)
        fields["active_effects"] = .list(type: 10, [effect("speed", 1)])
        value.entities = [.compound(fields)]
        try StructureFormat.write(value, to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, try XCTUnwrap(value.entities))).first)
        session.choosePointerTool(.select)
        session.input.prefersLook = false
        editing.select(entity)
        await editing.waitForSelection()
        session.maps.shown = false
        session.camera.position = entity.position + SIMD3(0, 1, -7)
        session.camera.yaw = 0
        session.camera.pitch = 0
        let history = await editing.document.history()
        let revision = await editing.document.revision
        let scene = NSHostingView(rootView: SceneTargetLabels(session: session, editing: editing).frame(width: 1400, height: 900).hoverHints())
        scene.frame = CGRect(x: 0, y: 0, width: 1400, height: 900)
        await waitForHints(in: scene, ["Health\n20 hearts · 40 HP"])
        let sceneHealth = targets(scene).filter { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }
        XCTAssertEqual(sceneHealth.count, 1)
        let sceneValue = try XCTUnwrap(sceneHealth.first?.accessibilityHelp())
        XCTAssertTrue(sceneValue.contains("20 hearts · 40 HP"))
        try snapshot(scene, name: "entity-status-scene")
        let coordinator = try XCTUnwrap(session.coordinator)
        for _ in 0..<100 {
            if await coordinator.statistics().active == 0 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let prepared = await coordinator.statistics()
        XCTAssertEqual(prepared.active, 0)
        for index in 0..<24 {
            session.camera.yaw = index % 2 == 0 ? 1 : 0
            scene.layoutSubtreeIfNeeded()
            await Task.yield()
        }
        let rotated = await coordinator.statistics()
        XCTAssertEqual(rotated.readCount, prepared.readCount)
        XCTAssertEqual(rotated.products.decodes, prepared.products.decodes)
        session.maps.shown = true
        session.maps.names = false
        session.maps.radius = 1.5
        session.maps.pinnedCenter = SIMD3(16, 0, 16)
        let frame = MapFrame(
            origin: .init(x: 0, z: 0), width: 64, pixels: Data(count: 64 * 64 * 4), loaded: 1, total: 1,
            entities: [MapEntity(name: "Status Cow", position: .init(x: 2, y: 1, z: 2), entity: entity)])
        let map = NSHostingView(
            rootView: MapCanvas(session: session, frame: frame, image: nil, projection: .top, usesMetal: false)
                .frame(width: 700, height: 700).hoverHints())
        map.frame = CGRect(x: 0, y: 0, width: 700, height: 700)
        await waitForHints(in: map, [sceneValue])
        let mapHealth = targets(map).filter { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }
        XCTAssertEqual(mapHealth.count, 1)
        XCTAssertEqual(sceneValue, mapHealth.first?.accessibilityHelp())
        try snapshot(map, name: "entity-status-map")
        let afterHistory = await editing.document.history()
        let afterRevision = await editing.document.revision
        XCTAssertEqual(afterHistory.cursor, history.cursor)
        XCTAssertEqual(afterRevision, revision)
        XCTAssertEqual(editing.selectedEntity?.data, entity.data)
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        await session.shutdown()
    }

    func testDensePreparedMarkerStatusCostAndRetentionAreBounded() throws {
        let effects = (0..<1000).map { NBT.compound(["id": .string("example:effect_\($0)"), "duration": .int(200)]) }
        let entities = (0..<20000).map { index in
            let position = BlockPosition(x: index % 200, y: 1, z: index / 200)
            let entity = WorldEntity(
                id: "minecraft:cow", position: position.vector, yaw: 0,
                data: .compound(["UUID": .ints([1, 2, 3, Int32(index)]), "Health": .float(40), "active_effects": .list(type: 10, effects)]))
            return MapEntity(name: "Saved cow \(index)", position: position, entity: entity)
        }
        let size = CGSize(width: 640, height: 640)
        var baseline: [Double] = []
        var withStatus: [Double] = []
        var counts: [Int] = []
        var before: ProcessMemory?
        var after: ProcessMemory?
        for index in 0..<65 {
            let selected = try XCTUnwrap(entities[10000 + index].entity)
            let region = MapViewRegion(center: SIMD3(100, 0, 50), span: 240 - Double(index) * 0.5, projection: .top)
            for enabled in index % 2 == 0 ? [false, true] : [true, false] {
                let milliseconds = autoreleasepool {
                    let start = ProcessInfo.processInfo.systemUptime
                    let markers = MapMarkerLayout.visible(entities, region: region, size: size, icons: true, selected: selected)
                    if enabled {
                        let status = EntityStatus(entity: selected, name: "Saved cow")
                        XCTAssertEqual(status.effects.count, 32)
                        XCTAssertEqual(status.unpreparedEffects, 968)
                        if let point = markers.first?.point {
                            _ = EntityStatusPlacement(anchor: MapMarkerLayout.nameAnchor(at: point), status: status, availableWidth: size.width)
                        }
                    }
                    if enabled, index >= 5 { counts.append(markers.count) }
                    return (ProcessInfo.processInfo.systemUptime - start) * 1000
                }
                if index >= 5 { if enabled { withStatus.append(milliseconds) } else { baseline.append(milliseconds) } }
            }
            if index == 4 { before = ProcessMemory.read() }
        }
        after = ProcessMemory.read()
        XCTAssertEqual(baseline.count, 60)
        XCTAssertEqual(withStatus.count, 60)
        if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            let report: [String: Any] = [
                "entities": entities.count, "effect_entries_per_entity": 1000, "prepared_effect_limit": 32,
                "baseline_layout_ms": baseline, "layout_and_status_ms": withStatus, "visible_markers": counts,
                "memory_after_warmup": before?.fields ?? [:], "memory_after_60_pairs": after?.fields ?? [:],
                "scope": "Prepared marker grouping and one status/placement; excludes world I/O, SwiftUI presentation and GPU rendering.",
            ]
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent("entity-status-dense.json"))
        }
    }

    func testSharedCardShowsOneSavedHealthRowAndTheSameNamedEffectsForHoverAndSelection() async throws {
        let guide = ResourceGuide(
            entries: ["speed", "poison", "glowing"].map {
                .init(id: "minecraft:" + $0, name: $0.capitalized, kinds: ["effect"], description: "", tags: [], properties: [:])
            })
        let data: NBT = .compound([
            "Health": .float(40), "Fire": .short(20), "NoAI": .byte(1), "Invulnerable": .byte(1),
            "active_effects": .list(type: 10, [effect("speed", 1), effect("poison", 0), effect("glowing", 0)]),
        ])
        let entity = WorldEntity(id: "minecraft:sheep", position: .zero, yaw: 0, data: data)
        let status = EntityStatus(entity: entity, name: "A named sheep", guide: guide)
        for selected in [false, true] {
            let host = NSHostingView(rootView: EntityStatusCard(status: status, materials: nil, selected: selected).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 480, height: EntityStatusCard.height(status))
            await waitForHints(in: host, ["Health\n20 hearts · 40 HP", "Speed 2\n", "Poison\n", "Glowing\n", "Saved entity details\n"])
            let hints = targets(host)
            let health = hints.filter { $0.accessibilityHelp()?.hasPrefix("Health\n") == true }
            XCTAssertEqual(health.count, 1)
            XCTAssertTrue(health.first?.accessibilityHelp()?.contains("20 hearts · 40 HP") == true)
            XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Speed 2\n") == true })
            XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Poison\n") == true })
            XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Glowing\n") == true })
            XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Saved entity details\n") == true })
            for hint in hints where !hint.visibleRect.isEmpty {
                let rect = hint.convert(hint.bounds, to: host)
                XCTAssertGreaterThanOrEqual(rect.minX, 0)
                XCTAssertLessThanOrEqual(rect.maxX, 480)
                XCTAssertLessThanOrEqual(rect.maxY, EntityStatusCard.height(status) + 0.5)
            }
            try snapshot(host, name: selected ? "entity-status-selected" : "entity-status-hover")
        }
        XCTAssertEqual(entity.data, data)
    }

    func testMissingPlayerHealthDoesNotBecomeTwentyAndModMaximumDoesNotBecomeNative() async throws {
        for fields in [[String: NBT](), ["attributes": .list(type: 10, [.compound(["id": .string("example:max_health"), "base": .double(100)])])]] {
            let entity = WorldEntity(id: "minecraft:player", position: .zero, yaw: 0, data: .compound(fields))
            let status = EntityStatus(entity: entity, name: "ExampleUser")
            XCTAssertNil(status.health)
            XCTAssertNil(status.maximumHealth)
            let host = NSHostingView(rootView: EntityStatusCard(status: status, materials: nil, selected: true, availableWidth: 208).hoverHints())
            host.frame = CGRect(x: 0, y: 0, width: 208, height: 100)
            await waitForHints(in: host, ["Saved entity details\n"])
            XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Health\n") == true })
            XCTAssertEqual(EntityStatusLayout(status, width: 208).omitted, 0)
            XCTAssertEqual(targets(host).filter { $0.accessibilityHelp()?.hasPrefix("Saved entity details\n") == true }.count, 1)
        }
    }

    func testLongUnknownModNameAndEffectDetailsStayInsideTheCompactCard() async throws {
        let entity = WorldEntity(
            id: "workshop:cloud_sheep", position: .zero, yaw: 0,
            data: .compound([
                "Health": .float(40), "Fire": .short(20), "NoAI": .byte(1),
                "active_effects": .list(type: 10, (0..<1000).map { .compound(["id": .string("workshop:cloud_effect_\($0)"), "duration": .int(200)]) }),
            ]))
        let status = EntityStatus(entity: entity, name: "A very long custom creature name with a preserved unknown namespace")
        XCTAssertTrue(status.name.contains("workshop:cloud_sheep"))
        let host = NSHostingView(rootView: EntityStatusCard(status: status, materials: nil, selected: true, availableWidth: 208).hoverHints())
        let layout = EntityStatusLayout(status, width: 208)
        host.frame = CGRect(x: 0, y: 0, width: 208, height: layout.height)
        let details = Array(repeating: "Saved entity details\n", count: layout.omitted > 0 ? 2 : 1)
        let effects = status.effects.prefix(layout.effects).map { $0.title + "\n" }
        await waitForHints(in: host, ["Health\n"] + details + effects)
        XCTAssertTrue(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Saved entity details\n") == true })
        for hint in targets(host) where !hint.visibleRect.isEmpty {
            let rect = hint.convert(hint.bounds, to: host)
            XCTAssertGreaterThanOrEqual(rect.minX, 0)
            XCTAssertLessThanOrEqual(rect.maxX, 208)
            XCTAssertGreaterThanOrEqual(rect.minY, 0)
            XCTAssertLessThanOrEqual(rect.maxY, EntityStatusCard.height(status, width: 208) + 0.5)
        }
        try snapshot(host, name: "entity-status-long-mod-name")
    }

    private func effect(_ id: String, _ amplifier: Int8) -> NBT {
        .compound(["id": .string("minecraft:" + id), "amplifier": .byte(amplifier), "duration": .int(400)])
    }

    private func targets(_ view: NSView) -> [HoverHintTarget] {
        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(targets)
    }

    private func waitForHints(in view: NSView, _ prefixes: [String]) async {
        let expected = Dictionary(grouping: prefixes, by: { $0 }).mapValues(\.count)
        await waitForLayout(
            view,
            when: {
                let hints = self.targets(view).compactMap { $0.accessibilityHelp() }
                return expected.allSatisfy { prefix, count in hints.filter { $0.hasPrefix(prefix) }.count >= count }
            })
    }

    private func snapshot(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}
