import Editing
import Formats
import Meshing
import PixelUI
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Shell

@MainActor final class InspectorPresentationTests: XCTestCase {
    func testApplyStaysImmediatelyBeforeCancelAndErrorsDoNotMoveControls() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 0, z: 4)))
        let host = makeHost(
            VStack(spacing: 0) {
                ActionBar(session: session)
                WorkspaceInspector(session: session, editing: editing, height: 684)
            })
        await waitForLayout(
            host,
            when: {
                ["Apply · Return", "Cancel preview · Esc", "Copy · ⌘C", "Move"].allSatisfy { self.hint($0, in: host) != nil }
            })
        let apply = try frame("Apply · Return", in: host)
        let cancel = try frame("Cancel preview · Esc", in: host)
        XCTAssertEqual(apply.maxX + 4, cancel.minX, accuracy: 0.5)
        let copy = try frame("Copy · ⌘C", in: host)
        let move = try frame("Move", in: host)
        XCTAssertEqual(copy.minX, move.maxX + 4, accuracy: 0.5)
        let actions = SelectionActions(editing: editing, session: session)
        let positions = try Dictionary(
            uniqueKeysWithValues: actions.actions.map { action in
                let title = actions.command(action).title
                return (title, try frame(title, in: host))
            })
        let bounds = positions.values.reduce(CGRect.null) { $0.union($1) }
        XCTAssertEqual(bounds.midX, host.bounds.midX, accuracy: 0.5)
        XCTAssertTrue(host.bounds.contains(bounds))
        session.setApplyImmediately(true)
        XCTAssertTrue(editing.brushModel.applyImmediately)
        editing.fail(WorldError.invalid("A deliberately long placement error that remains available in Issues"))
        await waitForLayout(
            host,
            when: {
                self.popups(in: host).contains { $0.titleOfSelectedItem == "Immediate" && Set($0.itemTitles) == Set(["Preview", "Immediate"]) }
            })
        XCTAssertEqual(try frame("Apply · Return", in: host), apply)
        XCTAssertEqual(try frame("Cancel preview · Esc", in: host), cancel)
        XCTAssertTrue(hint("Apply · Return", in: host)?.accessibilityHelp()?.contains("\nUnavailable:") == true)
        XCTAssertTrue(hint("Cancel preview · Esc", in: host)?.accessibilityHelp()?.contains("\nUnavailable:") == true)
        XCTAssertEqual(try frame("Copy · ⌘C", in: host), copy)
        for (title, position) in positions { XCTAssertEqual(try frame(title, in: host), position, title) }
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("A deliberately long placement error") == true })
        try snapshot(host, name: "inspector-stable-actions")
        await session.shutdown()
    }

    func testQuarterTurnsKeepTheInspectorPreviewAndApplyAtTheSamePosition() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 8, y: 0, z: 2), .init(x: 10, y: 0, z: 4)))
        session.setApplyImmediately(false)
        let host = makeHost(
            VStack(spacing: 0) {
                ActionBar(session: session)
                WorkspaceInspector(session: session, editing: editing, height: 684)
            })
        await waitForLayout(host, when: { self.hint("3D preview", in: host) != nil && self.hint("Apply · Return", in: host) != nil })
        let model = try frame("3D preview", in: host)
        let apply = try frame("Apply · Return", in: host)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.contains("90° around") == true })
        XCTAssertFalse(hints(host).contains { ["Position", "Rotation"].contains($0.accessibilityHelp() ?? "") })
        for _ in 0..<3 {
            editing.blockTransform.rotate(around: .y, quarters: 1, from: editing.blockTransform.rotation, in: editing)
            editing.blockTransform.finish(in: editing)
            await editing.blockTransform.waitUntilIdle()
            XCTAssertNotNil(editing.preview?.placement?.source)
            await waitForLayout(host)
            XCTAssertEqual(try frame("Apply · Return", in: host), apply)
            XCTAssertEqual(try frame("3D preview", in: host), model)
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Rotation · ") == true })
        }
        try snapshot(host, name: "inspector-quarter-turn-preview")
        await session.shutdown()
    }

    func testTerrainIsAnExplicitModeAndPaintRestoresOnlyPainting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.terrain)
        XCTAssertEqual(session.editorMode, .terrain)
        XCTAssertTrue(session.canBrushScene)
        XCTAssertFalse(session.paintCatalogShown)
        editing.brushModel.terrainOperation = .smooth
        let terrain = makeHost(WorkspaceInspector(session: session, editing: editing, height: 720))
        func segments(_ view: NSView) -> [NSSegmentedControl] {
            (view as? NSSegmentedControl).map { [$0] } ?? view.subviews.flatMap(segments)
        }
        func showsOperation(_ operation: TerrainOperation) -> Bool {
            guard let choices = segments(terrain).first, (0..<choices.segmentCount).contains(choices.selectedSegment) else { return false }
            return choices.label(forSegment: choices.selectedSegment) == operation.rawValue
        }
        await waitForLayout(
            terrain,
            when: {
                showsOperation(.smooth) && self.hint("Terrain operation", in: terrain) != nil
                    && self.hint("Brush footprint", in: terrain, exact: false) != nil
            })
        let modes = try frame("Terrain operation", in: terrain)
        let footprint = try frame("Brush footprint", in: terrain, exact: false)
        let choices = try XCTUnwrap(segments(terrain).first)
        XCTAssertEqual((0..<choices.segmentCount).compactMap { choices.label(forSegment: $0) }, ["Raise", "Lower", "Level", "Smooth"])
        XCTAssertEqual(choices.selectedSegment, 3)
        choices.selectedSegment = 0
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(choices.action), to: choices.target, from: choices))
        XCTAssertEqual(editing.brushModel.terrainOperation, .raise)
        XCTAssertEqual(modes.height, Appearance.controlHeight)
        XCTAssertEqual(footprint.height, Appearance.controlHeight)
        XCTAssertGreaterThan(footprint.minY, modes.maxY)
        editing.brushModel.terrainShape = .square
        await waitForLayout(terrain, when: { self.hint("Brush footprint · Square", in: terrain, exact: false) != nil })
        XCTAssertEqual(try frame("Brush footprint", in: terrain, exact: false), footprint)
        XCTAssertTrue(hints(terrain).contains { $0.accessibilityHelp()?.hasPrefix("Brush footprint · Square") == true })
        editing.brushModel.terrainShape = .disk
        await waitForLayout(terrain, when: { self.hint("Brush footprint · Round", in: terrain, exact: false) != nil })
        for operation in TerrainOperation.allCases {
            editing.brushModel.terrainOperation = operation
            await waitForLayout(terrain, when: { showsOperation(operation) })
            XCTAssertEqual(try frame("Terrain operation", in: terrain), modes)
            XCTAssertEqual(try frame("Brush footprint", in: terrain, exact: false), footprint)
        }
        editing.brushModel.terrainOperation = .smooth
        await waitForLayout(terrain, when: { showsOperation(.smooth) })
        try snapshot(terrain, name: "inspector-terrain")
        session.choosePointerTool(.paint)
        XCTAssertEqual(session.editorMode, .paint)
        XCTAssertEqual(editing.brushModel.terrainOperation, .smooth)
        XCTAssertTrue(session.paintCatalogShown)
        let paint = makeHost(WorkspaceInspector(session: session, editing: editing, height: 720))
        await waitForLayout(paint)
        XCTAssertFalse(hints(paint).contains { $0.accessibilityHelp()?.hasPrefix("Brush operation") == true })
        try snapshot(paint, name: "inspector-paint")
        session.choosePointerTool(.terrain)
        XCTAssertEqual(editing.brushModel.terrainOperation, .smooth)
        await session.shutdown()
    }

    func testAnalysisCalculatesOnOpeningAndKeepsCommandsAboveTheReport() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(try XCTUnwrap(editing.documentBounds))
        let host = makeHost(WorkspaceInspector(session: session, editing: editing, height: 1100, initialPage: .info), height: 1100)
        await waitForLayout(host, when: { self.hint("Copy · ⌘C", in: host) != nil })
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Analyze selection\n") == true })
        let clipboard = try frame("Copy · ⌘C", in: host)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Copy trimmed\n") == true })
        await editing.waitForDataChange()
        await waitForLayout(host, when: { editing.currentAnalysis != nil })
        let result = try XCTUnwrap(editing.currentAnalysis)
        XCTAssertEqual(result.analysis.structure.occupiedCells, 35)
        XCTAssertEqual(result.materials.map(\.count), [27, 8])
        XCTAssertEqual(result.analysis.connectedComponents, 2)
        XCTAssertEqual(try frame("Copy · ⌘C", in: host), clipboard)
        try snapshot(host, name: "inspector-analysis")
        let report = makeHost(SelectionAnalysisPanel(result: result, materials: editing.exportMaterials).padding(8), height: 860)
        await waitForLayout(report)
        try snapshot(report, name: "selection-analysis")
        await session.shutdown()
    }

    func testNewSymbolsHaveNativeImages() {
        XCTAssertNotEqual(PixelActionSymbols.systemSymbol("arrow.clockwise"), PixelActionSymbols.systemSymbol("rotate.right"))
        XCTAssertNotEqual(PixelActionSymbols.systemSymbol("arrow.counterclockwise"), PixelActionSymbols.systemSymbol("rotate.left"))
        for name in [
            "camera.viewfinder", "person.crop.rectangle", "mountain.2", "tree", "door.left.hand.closed", "square.on.square.dashed", "rotate.3d",
            "checkmark.shield", "arrow.clockwise", "arrow.counterclockwise", "rotate.right", "rotate.left",
        ] {
            XCTAssertNotNil(NSImage(systemSymbolName: PixelActionSymbols.systemSymbol(name), accessibilityDescription: nil), name)
        }
    }

    func testDimensionMenuNamesAndSwitchesTheActualWorldDimension() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(metadata), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        for folder in ["DIM-1/region", "DIM1/region"] {
            try FileManager.default.createDirectory(at: world.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        let host = makeHost(WorkspaceToolbar(session: session, editing: editing).frame(width: 320), height: 150)
        func dimensionMenu() -> NSPopUpButton? {
            self.popups(in: host).first { Set($0.itemTitles) == Set(["Overworld", "Nether", "The End"]) }
        }
        await waitForLayout(host, when: { dimensionMenu()?.titleOfSelectedItem == "Overworld" })
        let menu = try XCTUnwrap(dimensionMenu())
        XCTAssertEqual(menu.titleOfSelectedItem, "Overworld")
        menu.selectItem(withTitle: "Nether")
        XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
        await waitForLayout(host, when: { session.openingStage != nil || session.dimensionID == "minecraft:the_nether" })
        await session.waitForOpening()
        XCTAssertEqual(session.dimensionID, "minecraft:the_nether")
        await session.shutdown()
    }

    private func makeHost<V: View>(_ view: V, height: CGFloat = 720) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light)
                    .buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 320, height: height)
        return host
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        if let target = view as? HoverHintTarget { return [target] }
        return view.subviews.flatMap(hints)
    }

    private func popups(in view: NSView) -> [NSPopUpButton] {
        (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popups)
    }

    private func hint(_ title: String, in host: NSView, exact: Bool = true) -> HoverHintTarget? {
        hints(host).first {
            let text = $0.accessibilityHelp()?.components(separatedBy: "\n").first ?? ""
            return exact ? text == title : text.hasPrefix(title)
        }
    }

    private func frame(_ title: String, in host: NSView, exact: Bool = true) throws -> CGRect {
        let target = try XCTUnwrap(hint(title, in: host, exact: exact), title)
        return target.convert(target.bounds, to: host)
    }

    private func snapshot(_ host: NSView, name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}
