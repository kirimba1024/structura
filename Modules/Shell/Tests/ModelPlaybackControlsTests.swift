import AppKit
import Editing
import Formats
import PixelUI
import Rendering
import SwiftUI
import WorldModel
import XCTest

@testable import Shell

@MainActor final class ModelPlaybackControlsTests: XCTestCase {
    func testCompactMenuSliderAndReducedMotionKeepTheSelectedEntityUnchanged() async throws {
        let prepared = try livingFixture()
        let fixture = prepared.fixture
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entities = prepared.entities
        let first = try XCTUnwrap(entities.first)
        let second = try XCTUnwrap(entities.last)
        let source = try Data(contentsOf: fixture.file)
        editing.select(first)
        await editing.waitForSelection()
        for width in [304.0, 320.0] {
            session.modelPlayback.select(.still)
            let host = makeHost(ModelPlaybackControls(session: session, editing: editing, animationReady: true, reduceMotion: false), width: width, height: 76)
            try await settle(host)
            let menu = try animationMenu(host)
            XCTAssertEqual(menu.itemTitles, ["Still", "Idle", "Walk", "Hurt", "Death"])
            let speed = try XCTUnwrap(descendants(host).compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles.first == "×0.25" })
            choose("Idle", in: menu)
            try await settle(host)
            XCTAssertEqual(session.modelPlayback.clip, .idle)
            XCTAssertTrue(speed.isEnabled)
            choose("×0.25", in: speed)
            try await settle(host)
            XCTAssertEqual(session.modelPlayback.speed, 0.25)
            XCTAssertGreaterThanOrEqual(speed.bounds.width + 0.5, try XCTUnwrap(speed.cell).cellSize.width)
            XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Pause animation\n") == true })
            session.modelPlayback.toggle()
            try await settle(host)
            XCTAssertTrue(session.modelPlayback.paused)
            XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Play animation\n") == true })
            choose("Hurt", in: menu)
            await session.modelPlayback.preparation.wait()
            session.modelPlayback.seek(0.25)
            try await settle(host)
            XCTAssertEqual(hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Animation position\n") == true }.count, 1)
            XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Animation position · 0.25 / ") == true })
            let middle = try pixels(host)
            session.modelPlayback.seek(0.4)
            try await settle(host)
            XCTAssertNotEqual(try pixels(host), middle)
            XCTAssertEqual(session.modelPlayback.time(), 0.4, accuracy: 0.001)
            XCTAssertTrue(session.modelPlayback.paused)
            for control in [menu as NSView, speed] + hints(host) {
                let frame = control.convert(control.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5)
                XCTAssertLessThanOrEqual(frame.maxX, width + 0.5)
                XCTAssertGreaterThanOrEqual(frame.minY, -0.5)
                XCTAssertLessThanOrEqual(frame.maxY, 76.5)
            }
            XCTAssertEqual(menu.bounds.height, 28, accuracy: 0.5)
            try save(host, name: "animation-controls-\(Int(width))-hurt")
            editing.select(second)
            try await settle(host)
            XCTAssertEqual(session.modelPlayback.clip, .still)
            XCTAssertEqual(menu.titleOfSelectedItem, "Still")
            editing.select(first)
            let reduced = makeHost(
                ModelPlaybackControls(session: session, editing: editing, animationReady: true, reduceMotion: true), width: width, height: 76)
            try await settle(reduced)
            let reducedMenu = try animationMenu(reduced)
            XCTAssertEqual(reducedMenu.itemTitles, ["Still"])
            XCTAssertFalse(reducedMenu.isEnabled)
            XCTAssertTrue(hints(reduced).contains { $0.accessibilityHelp()?.contains("Reduce Motion is on") == true })
            XCTAssertFalse(hints(reduced).contains { $0.accessibilityHelp()?.hasPrefix("Animation position\n") == true })
            try save(reduced, name: "animation-controls-\(Int(width))-reduced")
        }
        session.modelPlayback.select(.still)
        let limited = makeHost(ModelPlaybackControls(session: session, editing: editing, animationReady: false, reduceMotion: false), width: 304, height: 76)
        try await settle(limited)
        XCTAssertEqual(try animationMenu(limited).itemTitles, ["Still", "Hurt"])
        XCTAssertTrue(hints(limited).contains { $0.accessibilityHelp()?.contains("Motion previews are not ready") == true })
        XCTAssertFalse(hints(limited).contains { $0.accessibilityHelp()?.contains("Try Walk") == true })
        let itemData = try SNBT.decode("{id:'minecraft:item',UUID:[I;5,6,7,8],Pos:[1d,1d,1d],Item:{id:'minecraft:stone',count:1}}")
        editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, [itemData])).first))
        try await settle(limited)
        XCTAssertEqual(try animationMenu(limited).itemTitles, ["Still"])
        XCTAssertTrue(hints(limited).contains { $0.accessibilityHelp()?.contains("no supported creature animation") == true })
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testSelectedEntityUsesTheCommonSceneControlsInsideASchematic() async throws {
        let prepared = try livingFixture()
        let fixture = prepared.fixture
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let source = try Data(contentsOf: fixture.file)
        original.select(try XCTUnwrap(prepared.entities.first))
        await original.waitForSelection()
        root.isolateSelection()
        await root.workshop.waitUntilReady()
        let session = try XCTUnwrap(root.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(editing.selectedEntity)
        editing.projections.shown = true
        editing.projections.mode = .model
        await editing.projections.waitUntilIdle()
        XCTAssertNotNil(editing.projections.model)
        session.sceneAnimation.prepare(in: session)
        await session.sceneAnimation.work.wait()
        XCTAssertNotNil(session.sceneAnimation.target, session.sceneAnimation.failure ?? "No selected entity target")
        session.modelPlayback.select(.still)
        let host = makeHost(SceneEntityAnimationPanel(session: session, editing: editing), width: 320, height: 240)
        try await settle(host)
        let menu = try animationMenu(host)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertEqual(menu.itemTitles, ["Still"])
            XCTAssertFalse(menu.isEnabled)
        } else {
            XCTAssertEqual(menu.itemTitles, ["Still", "Idle", "Walk", "Hurt", "Death"])
            XCTAssertFalse(
                hints(host).contains {
                    $0.accessibilityHelp()?.hasPrefix("Hurt reaction\n") == true || $0.accessibilityHelp()?.hasPrefix("Idle animation\n") == true
                })
            choose("Hurt", in: menu)
            await session.modelPlayback.preparation.wait()
            session.modelPlayback.seek(0.25)
            try await settle(host)
            XCTAssertEqual(session.modelPlayback.hurtKey(in: editing), try EntityTree.digest(EntityTree.renderNode(entity.data)))
            XCTAssertEqual(menu.titleOfSelectedItem, "Hurt")
            let sliders = hints(host).filter { $0.accessibilityHelp()?.hasPrefix("Animation position\n") == true }
            XCTAssertEqual(sliders.count, 1)
            try save(host, name: "animation-controls-selected-entity")
            session.clearSelection()
            await editing.waitForSelection()
            try await settle(host)
            XCTAssertEqual(menu.itemTitles, ["Still"])
            XCTAssertEqual(session.modelPlayback.clip, .still)
            XCTAssertFalse(session.modelPlayback.isAnimating(in: editing))
            editing.select(entity)
        }
        XCTAssertEqual(editing.selectedEntity?.data, entity.data)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await root.shutdown()
    }

    func testApproximateIdleMenusExplainEachKindAndKeepStillAsTheDefault() async throws {
        for (kind, duration, explanation) in [("squid", 2.4, "squid's animation timing"), ("witch", 10.0, "witch's runtime ID")] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:" + kind)
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
            editing.select(entity)
            await editing.waitForSelection()
            XCTAssertEqual(session.modelPlayback.clip, .still)
            let controls = ModelPlaybackControls(session: session, editing: editing, animationReady: true, reduceMotion: false)
            let host = makeHost(controls, width: 320, height: 76)
            await waitForLayout(host, when: { (try? self.animationMenu(host).itemTitles.contains("Idle (approximate)")) == true })
            let menu = try animationMenu(host)
            XCTAssertTrue(menu.itemTitles.contains("Idle (approximate)"))
            XCTAssertTrue(controls.availabilityText.contains("Approximate idle"))
            XCTAssertTrue(controls.availabilityText.contains(explanation))
            choose("Idle (approximate)", in: menu)
            await session.modelPlayback.preparation.wait()
            await waitForLayout(host)
            XCTAssertEqual(session.modelPlayback.clip, .idle)
            XCTAssertEqual(session.modelPlayback.duration, duration, accuracy: 0.000001)
            XCTAssertFalse(editing.statusModel.isDirty)
            XCTAssertEqual(editing.selectedEntity?.data, entity.data)
            XCTAssertEqual(ModelPlayback.title(.idle, entity: entity), "Idle (approximate)")
            XCTAssertEqual(ModelPlayback.title(.still, entity: entity), "Still")
            await session.shutdown()
        }
    }

    func testStandingCreaturesExplainMissingIdleAndOfferOnlyPlayableAlternatives() async throws {
        for (kind, walks) in [("cow", true), ("snow_golem", false)] {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:" + kind)
            defer { fixture.remove() }
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
            let disk = try Data(contentsOf: fixture.file)
            let before = await editing.document.snapshot().stateDigest
            editing.select(entity)
            await editing.waitForSelection()
            session.sceneAnimation.prepare(in: session)
            await session.sceneAnimation.work.wait()
            XCTAssertNotNil(session.sceneAnimation.ready, session.sceneAnimation.failure ?? "No animation geometry")
            for width in [304.0, 320.0] {
                let controls = ModelPlaybackControls(
                    session: session, editing: editing, animationReady: session.sceneAnimation.ready != nil, reduceMotion: false, scene: true)
                let host = makeHost(controls, width: width, height: 76)
                try await settle(host)
                let menu = try animationMenu(host)
                XCTAssertEqual(menu.itemTitles, walks ? ["Still", "Walk", "Hurt", "Death"] : ["Still", "Hurt", "Death"])
                XCTAssertEqual(controls.availabilityText.contains("In Minecraft this mob stands still. Try Walk."), walks)
                XCTAssertFalse(controls.availabilityText.contains("Approximate idle"))
                if walks {
                    choose("Walk", in: menu)
                    try await settle(host)
                    session.modelPlayback.seek(0.25)
                    XCTAssertEqual(session.modelPlayback.clip, .walk)
                    XCTAssertNotNil(session.sceneAnimation.animation(in: editing, playback: session.modelPlayback))
                    XCTAssertEqual(session.modelPlayback.position, 0.25, accuracy: 0.001)
                    session.selectSceneEntityClip(.still)
                    try await settle(host)
                }
            }
            let button = makeHost(SceneEntityAnimationButton(session: session, editing: editing), width: 28, height: 28)
            try await settle(button)
            XCTAssertEqual(
                hints(button).contains { $0.accessibilityHelp()?.contains("In Minecraft this mob stands still. Try Walk.") == true },
                walks && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            let reduced = ModelPlaybackControls(session: session, editing: editing, animationReady: true, reduceMotion: true)
            XCTAssertTrue(reduced.availabilityText.contains("Reduce Motion is on"))
            XCTAssertFalse(reduced.availabilityText.contains("Try Walk"))
            XCTAssertEqual(editing.selectedEntity?.data, entity.data)
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(after, before)
            XCTAssertFalse(editing.statusModel.isDirty)
            XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
            XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
            await session.shutdown()
        }
    }

    func testSavedCreaturePosesOfferPlayableClipsWithoutChangingData() async throws {
        var cases: [(kind: String, fields: [String: NBT], idle: Bool, walks: Bool)] = [
            ("bee", ["OnGround": .byte(1)], false, false),
            ("bee", ["OnGround": .byte(1), "Motion": .list(type: 6, [.double(0.1), .double(0), .double(0)]), "AngerTime": .int(100)], true, false),
            ("enderman", ["carriedBlockState": .compound(["Name": .string("minecraft:stone")])], false, true),
        ]
        cases.append(("fox", ["Crouching": .byte(1)], true, false))
        cases.append(("fox", ["Sleeping": .byte(1), "Crouching": .byte(1), "Age": .int(-100)], true, false))
        cases.append(("fox", ["Sleeping": .byte(1), "Crouching": .byte(1), "Sitting": .byte(1)], true, false))
        cases.append(("cow", ["Sitting": .byte(1), "Sleeping": .byte(1), "Crouching": .byte(1)], false, true))
        cases.append(("cat", ["Sitting": .byte(1)], false, false))
        cases.append(("wolf", ["Sitting": .byte(1)], false, false))
        cases.append(("camel", ["LastPoseTick": .long(-1234)], true, true))
        cases.append(("camel", ["LastPoseTick": .long(1234), "Sitting": .byte(1), "Sleeping": .byte(1), "Crouching": .byte(1)], true, true))
        cases.append(
            ("piglin", ["HandItems": .list(type: 10, [.compound([:]), .compound(["id": .string("minecraft:gold_ingot"), "count": .int(1)])])], true, true))
        cases.append(
            (
                "zombified_piglin",
                ["LeftHanded": .byte(1), "HandItems": .list(type: 10, [.compound(["id": .string("minecraft:iron_sword"), "count": .int(1)])])], true, true
            ))
        for (kind, fields, idle, walks) in cases {
            let fixture = try EditorFeedbackFixture(entityID: "minecraft:" + kind)
            defer { fixture.remove() }
            var value = fixture.value
            value.entities = try (value.entities ?? []).map { node in
                guard case .compound(var saved) = node else { throw WorldError.invalid("Expected a fixture entity") }
                saved.merge(fields) { _, value in value }
                saved["Foreign"] = .long(42)
                return .compound(saved)
            }
            try StructureFormat.write(value, to: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, value.entities ?? [])).first)
            let disk = try Data(contentsOf: fixture.file)
            let before = await editing.document.snapshot().stateDigest
            editing.select(entity)
            await editing.waitForSelection()
            session.sceneAnimation.prepare(in: session)
            await session.sceneAnimation.work.wait()
            XCTAssertNotNil(session.sceneAnimation.ready, session.sceneAnimation.failure ?? "No animation geometry")
            for width in [304.0, 320.0] {
                let controls = ModelPlaybackControls(
                    session: session, editing: editing, animationReady: session.sceneAnimation.ready != nil, reduceMotion: false, scene: true)
                let host = makeHost(controls, width: width, height: 76)
                try await settle(host)
                let menu = try animationMenu(host)
                let nativeClips = kind == "camel" ? ["Dash", "Sit", "Sit Pose", "Stand up"] : []
                let expected = ["Still"] + (idle ? ["Idle"] : []) + (walks ? ["Walk"] : []) + nativeClips + ["Hurt", "Death"]
                XCTAssertEqual(menu.itemTitles, expected, kind)
                XCTAssertEqual(controls.availabilityText.contains("Try Walk"), !idle && walks, kind)
                if idle || walks {
                    choose(idle ? "Idle" : "Walk", in: menu)
                    try await settle(host)
                    session.modelPlayback.seek(0.25)
                    XCTAssertEqual(session.modelPlayback.clip, idle ? .idle : .walk)
                    XCTAssertTrue(session.modelPlayback.paused)
                    XCTAssertNotNil(session.sceneAnimation.animation(in: editing, playback: session.modelPlayback))
                    session.selectSceneEntityClip(.still)
                    try await settle(host)
                }
                XCTAssertEqual(session.modelPlayback.clip, .still)
                XCTAssertEqual(menu.titleOfSelectedItem, "Still")
            }
            XCTAssertEqual(editing.selectedEntity?.data, entity.data)
            XCTAssertEqual(editing.selectedEntity?.data["Foreign"], .long(42))
            let after = await editing.document.snapshot().stateDigest
            XCTAssertEqual(after, before)
            XCTAssertFalse(editing.statusModel.isDirty)
            XCTAssertTrue(editing.statusModel.history.entries.allSatisfy { !$0.canInspect && !$0.countsBlocks })
            XCTAssertEqual(try Data(contentsOf: fixture.file), disk)
            await session.shutdown()
        }
    }

    private func livingFixture() throws -> (fixture: EditorFeedbackFixture, entities: [WorldEntity]) {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        var value = fixture.value
        value.entities = try (value.entities ?? []).map { node in
            guard case .compound(var fields) = node else { throw WorldError.invalid("Expected a fixture entity") }
            fields["Health"] = .float(20)
            return .compound(fields)
        }
        try StructureFormat.write(value, to: fixture.file)
        return (fixture, try WorldEntity.read(.list(type: 10, value.entities ?? [])))
    }
    private func makeHost<V: View>(_ view: V, width: Double, height: Double) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle())))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return host
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func hints(_ view: NSView) -> [HoverHintTarget] { descendants(view).compactMap { $0 as? HoverHintTarget } }
    private func animationMenu(_ view: NSView) throws -> NSPopUpButton {
        let menus = descendants(view).compactMap { $0 as? NSPopUpButton }.filter { $0.itemTitles.first == "Still" }
        XCTAssertEqual(menus.count, 1)
        return try XCTUnwrap(menus.first)
    }
    private func choose(_ title: String, in menu: NSPopUpButton) {
        menu.selectItem(withTitle: title)
        menu.sendAction(menu.action, to: menu.target)
    }
    private func settle(_ host: NSView) async throws {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
    }
    private func pixels(_ host: NSView) throws -> Data {
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return Data(bytes: try XCTUnwrap(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
    }
    private func save(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        for scale in [1, 2] {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale, bitsPerSample: 8,
                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                to: URL(fileURLWithPath: folder).appendingPathComponent(name + "-\(scale)x.png"))
        }
    }
}
