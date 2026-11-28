import Assets
import Concurrency
import DataEditing
import DataUI
import Document
import Formats
import Inspection
import Maps
import MapsCore
import Meshing
import PixelUI
import Streaming
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest

@testable import Concurrency
@testable import Editing
@testable import Shell
@testable import WorldModel

@MainActor final class InterfaceTests: XCTestCase {
    func testSearchOnlyCoversItsCompactContextAndReleasesTheRestOfTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let size = CGSize(width: 1040, height: 650)
        session.openSearch()
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "search-compact-context", nativeRouting: true,
            inspect: { host in
                XCTAssertEqual(session.scenePanelWidth, 0)
                XCTAssertFalse(session.sceneOverlayExclusions.contains { $0.width >= 300 && $0.height >= size.height - 16 })
                @MainActor func viewport(in view: NSView) -> MetalViewport? {
                    if let viewport = view as? MetalViewport { return viewport }
                    return view.subviews.lazy.compactMap { viewport(in: $0) }.first
                }
                let viewport = try XCTUnwrap(viewport(in: host))
                let point = CGPoint(x: 120, y: host.isFlipped ? 600 : size.height - 600)
                let hit = host.hitTest(host.convert(point, to: host.superview))
                XCTAssertTrue(hit === viewport || hit?.isDescendant(of: viewport) == true, "Actual hit: \(String(describing: hit))")
            })
        await session.shutdown()
    }

    func testSearchQueryAndResultActionsKeepTheirPositionsWhenChoosingAMatch() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let search = editing.search
        search.kind = .blocks
        search.text = "stone"
        search.find(selection: nil, cells: nil, center: .zero)
        await search.waitUntilIdle()
        let match = try XCTUnwrap(search.rows.first)
        for size in [CGSize(width: 304, height: 340), CGSize(width: 448, height: 440)] {
            var before: [CGRect] = []
            for chosen in [false, true] {
                search.chosen = chosen ? match : nil
                _ = try await loadedLayout(
                    ObjectSearchPanel(search: search, editing: editing, session: session, standalone: true, maximumHeight: size.height)
                        .hoverHints().frame(width: size.width, height: size.height),
                    size: size, name: "search-fixed-controls-\(Int(size.width))-\(chosen)",
                    inspect: { host in
                        let hints = self.reviewHintTargets(host)
                        let frames = try ["Find objects · Return", "Go to result", "Select result", "Inspect result"].map { name in
                            let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }, name)
                            let rect = target.convert(target.bounds, to: host)
                            XCTAssertTrue(host.bounds.contains(rect), name + " · " + rect.debugDescription)
                            return rect
                        }
                        if before.isEmpty { before = frames } else { XCTAssertEqual(frames, before) }
                    }, contentReady: true)
            }
        }
        await session.shutdown()
    }

    func testReplaceStaysInItsOwnCompactFormWithDirectMaterialsAndOptionalExpressions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.zero, .init(x: 2, y: 0, z: 2))
        editing.select(selection)
        session.openReplacement()
        let revision = await editing.document.revision
        _ = try await loadedLayout(
            ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: 360).hoverHints(), size: CGSize(width: 320, height: 360),
            name: "replace-selection-simple",
            inspect: { host in
                let hints = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp() }
                XCTAssertFalse(hints.contains { $0.hasPrefix("Block expressions\n") })
                XCTAssertTrue(hints.contains { $0.hasPrefix("All blocks\n") })
                XCTAssertTrue(hints.contains { $0.hasPrefix("Air\n") })
                XCTAssertTrue(hints.contains { $0.hasPrefix(editing.brushModel.applyImmediately ? "Replace selected blocks\n" : "Preview replacement\n") })
                XCTAssertFalse(hints.contains { $0.hasPrefix("Preview fill\n") })
                XCTAssertFalse(hints.contains { $0.hasPrefix("Extrude\n") })
            })
        XCTAssertEqual(session.editorMode, .select)
        XCTAssertTrue(session.canPickScene)
        XCTAssertEqual(editing.selection, selection)
        XCTAssertTrue(editing.materialModel.replaceAll)
        XCTAssertNil(editing.preview)
        editing.chooseReplacementSource("minecraft:stone")
        for (index, mode) in ReplaceMatchMode.allCases.enumerated() {
            editing.materialModel.replaceMatch = mode
            _ = try await loadedLayout(
                ReplaceSelectionPanel(session: session, editing: editing, maximumHeight: 360).hoverHints(), size: CGSize(width: 320, height: 360),
                name: "replace-matching-" + mode.rawValue,
                inspect: { host in
                    let choices = try XCTUnwrap(self.reviewDescendants(host).compactMap { $0 as? NSSegmentedControl }.first)
                    XCTAssertEqual((0..<choices.segmentCount).compactMap { choices.label(forSegment: $0) }, ["Exact state", "All states", "Material"])
                    XCTAssertEqual(choices.selectedSegment, index)
                    XCTAssertTrue(host.bounds.insetBy(dx: 7, dy: 7).contains(choices.convert(choices.bounds, to: host)))
                    let command = try XCTUnwrap(
                        self.reviewHintTargets(host).first {
                            $0.accessibilityHelp()?.hasPrefix(editing.brushModel.applyImmediately ? "Replace selected blocks\n" : "Preview replacement\n")
                                == true
                        })
                    XCTAssertGreaterThan(command.bounds.width, Appearance.controlHeight)
                    XCTAssertEqual(command.bounds.height, Appearance.controlHeight)
                    let next = (index + 1) % ReplaceMatchMode.allCases.count
                    choices.selectedSegment = next
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(choices.action), to: choices.target, from: choices))
                    XCTAssertEqual(editing.materialModel.replaceMatch, ReplaceMatchMode.allCases[next])
                    choices.selectedSegment = index
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(choices.action), to: choices.target, from: choices))
                    XCTAssertEqual(editing.selection, selection)
                    XCTAssertNil(editing.preview)
                })
        }
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        session.closeTools()
        await session.shutdown()
    }

    func testInspectorLeavesRegionCoordinatesAndQuarterTurnsToTheScene() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(.init(.init(x: 1, y: 1, z: 1), .init(x: 7, y: 3, z: 7)))
        for page in InspectorPage.allCases {
            _ = try await loadedLayout(
                WorkspaceInspector(session: session, editing: editing, height: 650, initialPage: page).hoverHints(),
                size: CGSize(width: 320, height: 650), name: "scene-bounds-inspector-" + page.title,
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Corner ") == true })
                    XCTAssertFalse(
                        hints.contains { $0.accessibilityHelp()?.hasPrefix("Rotate ") == true && $0.accessibilityHelp()?.contains("90° around") == true })
                    XCTAssertNotNil(hints.first { $0.accessibilityHelp()?.hasPrefix("Copy · ⌘C\n") == true })
                })
        }
        await session.shutdown()
    }

    func testSearchKeepsModePaddingAndPutsItsOwnActionsBelowTheModes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 650)
        session.openSearch()
        editing.search.kinds = [.inventory]
        for inSelection in [false, true] {
            editing.search.inSelection = inSelection
            let scopeTitle = inSelection ? "In selection" : "This structure"
            _ = try await loadedLayout(
                ToolWorkspace(session: session, editing: editing, section: .search).frame(width: size.width, height: size.height).hoverHints(),
                size: size, name: "search-mode-hierarchy-\(inSelection)",
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let names = ["Select", "Paint", "Erase", "Terrain", "Search", "Wiki"]
                    var row: [CGRect] = []
                    for (index, name) in names.enumerated() {
                        let matches = hints.filter { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true }
                        XCTAssertEqual(matches.count, 1, name)
                        let target = try XCTUnwrap(matches.first)
                        let rect = target.convert(target.bounds, to: host)
                        XCTAssertEqual(rect.minX, (size.width - (CGFloat(names.count) * 32 - 4)) / 2 + CGFloat(index) * 32, accuracy: 0.5, name)
                        XCTAssertEqual(rect.size, CGSize(width: 28, height: 28))
                        row.append(rect)
                    }
                    @MainActor func top(_ rect: CGRect) -> CGFloat { host.isFlipped ? rect.minY : host.bounds.height - rect.maxY }
                    for name in [scopeTitle, "Include saved player inventories", "Close search · Esc"] {
                        let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true })
                        let rect = target.convert(target.bounds, to: host)
                        let mode = try XCTUnwrap(row.first)
                        XCTAssertGreaterThan(top(rect), top(mode) + mode.height)
                        XCTAssertGreaterThanOrEqual(rect.minX, 8)
                        XCTAssertLessThanOrEqual(rect.maxX, 312)
                    }
                    let inventory = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(ObjectSearchKind.inventory.rawValue + "\n") == true })
                    let players = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Include saved player inventories\n") == true })
                    XCTAssertEqual(inventory.convert(inventory.bounds, to: host).minY, players.convert(players.bounds, to: host).minY, accuracy: 0.5)
                    let otherScope = inSelection ? "This structure" : "In selection"
                    XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix(otherScope + "\n") == true })
                })
        }
        await session.shutdown()
    }

    func testCoveredControlsClearNativeHintsAndKeepTheCurrentControl() async throws {
        func content(covered: Bool) -> some View {
            ZStack {
                Color.clear.frame(width: 80, height: 28).hoverHint("Lighting\nAdjust the scene.").hoverHintsEnabled(!covered)
                if covered { Color.clear.frame(width: 80, height: 28).hoverHint("Center map\nReturn to the camera.") }
            }.frame(width: 120, height: 60).hoverHints()
        }
        let host = NSHostingView(rootView: content(covered: false))
        host.frame.size = CGSize(width: 120, height: 60)
        await waitForLayout(host)
        let original = try XCTUnwrap(reviewHintTargets(host).first { $0.toolTip == "Lighting\nAdjust the scene." })
        XCTAssertEqual(original.accessibilityHelp(), original.toolTip)
        host.rootView = content(covered: true)
        await waitForLayout(host)
        let targets = reviewHintTargets(host)
        let hidden = try XCTUnwrap(targets.first { $0.accessibilityHelp() == "Lighting\nAdjust the scene." })
        XCTAssertFalse(hidden.enabled)
        XCTAssertNil(hidden.toolTip)
        let current = try XCTUnwrap(targets.first { $0.toolTip == "Center map\nReturn to the camera." })
        XCTAssertTrue(current.enabled)
        XCTAssertEqual(current.accessibilityHelp(), current.toolTip)
    }

    func testCameraEditsAndIssueStatesStayCompactWithoutAPopoverOrButtonPlate() async throws {
        let session = DocumentSession(options: try LaunchOptions(["--diagnostics", "off", "--no-cache"]))
        session.camera.position = SIMD3(-178.2, 117.4, 177.5)
        session.camera.yaw = 156.9
        session.camera.pitch = 14.5
        _ = try await loadedLayout(
            CameraValueField(session: session, target: .yaw, active: .constant(.yaw))
                .modifier(SceneReadoutAppearance()).padding(8).background(Color(red: 0.25, green: 0.45, blue: 0.7)),
            size: CGSize(width: 100, height: 40), name: "camera-inline-yaw",
            inspect: { host in
                @MainActor func fields(_ view: NSView) -> [NSTextField] {
                    (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
                }
                let field = try XCTUnwrap(fields(host).first { $0.isEditable })
                XCTAssertEqual(Double(field.stringValue), 156.9)
                XCTAssertLessThanOrEqual(field.convert(field.bounds, to: host).maxX, 100)
            })
        for count in [0, 1, 32] {
            let log = IssueLog(directory: nil, mode: .off)
            for index in 0..<count { log.report("Test issue \(index)") }
            _ = try await loadedLayout(
                IssuesButton(log: log, open: {}).padding(8).background(Color(red: 0.25, green: 0.45, blue: 0.7)),
                size: CGSize(width: 64, height: 44), name: "scene-issues-\(count)")
        }
        await session.shutdown()
    }

    func testPlacementAxisMenusRespectTheInspectorPaddingAtMinimumWidth() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(5, 1, 2), palette: [BlockState(name: "minecraft:stone", properties: [:])],
                indices: Array(repeating: 0, count: 10), objects: []))
        editing.paste(followCursor: false)
        editing.movePreview(to: .init(x: 3, y: 1, z: 3))
        await editing.previewWork.wait()
        session.openCopyOptions()
        _ = try await loadedLayout(
            CopyPlacementOptionsPanel(session: session, editing: editing, maximumHeight: 360).background(Appearance.paper),
            size: CGSize(width: 320, height: 360),
            name: "placement-axis-safe-inset",
            inspect: { host in
                var menus = 0
                @MainActor func inspect(_ view: NSView) {
                    if let menu = view as? NSPopUpButton, ["X", "Y", "Z"].contains(menu.titleOfSelectedItem ?? "") {
                        menus += 1
                        let rect = menu.convert(menu.bounds, to: host)
                        XCTAssertGreaterThanOrEqual(rect.minX, Appearance.panelPadding - 0.5)
                        XCTAssertLessThanOrEqual(rect.maxX, Appearance.panelWidth - Appearance.panelPadding + 0.5)
                        XCTAssertGreaterThanOrEqual(rect.width, Appearance.controlHeight)
                    }
                    for child in view.subviews { inspect(child) }
                }
                inspect(host)
                XCTAssertEqual(menus, 2)
                let action = try XCTUnwrap(
                    self.reviewHintTargets(host).first {
                        $0.accessibilityHelp()?.hasPrefix(editing.preview == nil ? "Use options\n" : "Update preview\n") == true
                    })
                XCTAssertGreaterThan(action.bounds.width, Appearance.controlHeight)
                XCTAssertEqual(action.bounds.height, Appearance.controlHeight)
            })
        editing.cancel()
        editing.retainClipboard(fixture.value)
        editing.paste(stamping: true)
        await editing.settleCurrentAction()
        _ = try await loadedLayout(
            CopyPlacementOptionsPanel(session: session, editing: editing, maximumHeight: 360).background(Appearance.paper),
            size: CGSize(width: 320, height: 360), name: "copy-options-contents",
            inspect: { host in
                for title in ["Place blocks", "Place entities", "Include air", "Copy spacing", "Rotation axis", "Mirror axis"] {
                    let control = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix(title) == true })
                    XCTAssertTrue(host.bounds.insetBy(dx: 7, dy: 7).contains(control.convert(control.bounds, to: host)), title)
                    XCTAssertEqual(control.bounds.height, Appearance.controlHeight, accuracy: 0.5)
                }
            })
        await session.shutdown()
    }

    func testNestedSectionsAlwaysExposeEveryLevelWithoutASecondClick() async throws {
        _ = try await loadedLayout(
            Section("Outer") {
                Section("Inner") {
                    Section("Deepest") {
                        Text("Typed fields").hoverHint("Deep fields are visible")
                    }
                }
            }.padding(8).background(Appearance.paper), size: CGSize(width: 320, height: 140),
            name: "audit-nested-sections",
            inspect: { host in
                let target = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == "Deep fields are visible" })
                XCTAssertGreaterThan(target.visibleRect.height, 10)
            })
    }

    func testOperationFormsKeepCommandsFixedAndShowOnlyCurrentParameters() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        await editing.waitForSelection()
        let size = CGSize(width: 304, height: 320)
        var cleanupFrame: CGRect?
        for operation in GroundCleanupOperation.allCases {
            editing.groundModel.cleanupOperation = operation
            _ = try await loadedLayout(
                GroundSeparationPanel(editing: editing, maximumHeight: size.height).hoverHints()
                    .frame(width: size.width, height: size.height, alignment: .topLeading), size: size, name: "cleanup-mode-" + operation.rawValue,
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let command = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(operation.rawValue + "\n") == true })
                    let rect = command.convert(command.bounds, to: host)
                    XCTAssertTrue(host.bounds.contains(rect))
                    XCTAssertGreaterThan(rect.width, Appearance.controlHeight)
                    if let cleanupFrame { XCTAssertEqual(rect, cleanupFrame) } else { cleanupFrame = rect }
                    let menu = try XCTUnwrap(
                        self.reviewDescendants(host).compactMap { $0 as? NSPopUpButton }.first { $0.titleOfSelectedItem == operation.rawValue })
                    XCTAssertGreaterThanOrEqual(menu.bounds.width + 0.5, try XCTUnwrap(menu.cell).cellSize.width)
                    XCTAssertTrue(host.bounds.insetBy(dx: 7, dy: 7).contains(menu.convert(menu.bounds, to: host)))
                    XCTAssertEqual(hints.contains { $0.accessibilityHelp()?.hasPrefix("Keep crops\n") == true }, operation == .foliage)
                    XCTAssertEqual(hints.contains { $0.accessibilityHelp()?.hasPrefix("Wall thickness · ") == true }, operation == .ground)
                })
        }
        var generationFrame: CGRect?
        for generator in StructureGenerator.allCases {
            editing.generationModel.selectedGenerator = generator
            _ = try await loadedLayout(
                StructureGenerationPanel(editing: editing, maximumHeight: size.height).hoverHints()
                    .frame(width: size.width, height: size.height, alignment: .topLeading), size: size, name: "generator-mode-" + generator.rawValue,
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let command = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(generator.rawValue + "\n") == true })
                    let rect = command.convert(command.bounds, to: host)
                    XCTAssertTrue(host.bounds.contains(rect))
                    XCTAssertGreaterThan(rect.width, Appearance.controlHeight)
                    if let generationFrame { XCTAssertEqual(rect, generationFrame) } else { generationFrame = rect }
                    let choices = try XCTUnwrap(self.reviewDescendants(host).compactMap { $0 as? NSSegmentedControl }.first)
                    XCTAssertEqual((0..<choices.segmentCount).compactMap { choices.label(forSegment: $0) }, ["Ground", "Dome"])
                    XCTAssertEqual(choices.selectedSegment, generator == .ground ? 0 : 1)
                    let variation = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("New variation\n") == true })
                    for control in [choices as NSView, command, variation] {
                        XCTAssertTrue(host.bounds.insetBy(dx: 7, dy: 7).contains(control.convert(control.bounds, to: host)))
                        XCTAssertEqual(control.bounds.height, Appearance.controlHeight)
                    }
                    choices.selectedSegment = generator == .ground ? 1 : 0
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(choices.action), to: choices.target, from: choices))
                    XCTAssertEqual(editing.generationModel.selectedGenerator, generator == .ground ? .dome : .ground)
                    choices.selectedSegment = generator == .ground ? 0 : 1
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(choices.action), to: choices.target, from: choices))
                    XCTAssertEqual(hints.contains { $0.accessibilityHelp()?.hasPrefix("Glass · ") == true }, generator == .dome)
                    XCTAssertEqual(hints.contains { $0.accessibilityHelp()?.hasPrefix("Depth · ") == true }, generator == .ground)
                    XCTAssertEqual(hints.contains { $0.accessibilityHelp()?.hasPrefix("Terrain reach · ") == true }, generator == .dome)
                })
        }
        var fileFrames: [CGRect] = []
        for fragments in [false, true] {
            session.fileFragmentsShown = fragments
            _ = try await loadedLayout(
                FilesWorkspace(editing: editing, session: session, maximumHeight: size.height).hoverHints()
                    .frame(width: size.width, height: size.height, alignment: .topLeading), size: size, name: "files-mode-\(fragments)",
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let frames = try ["Import structure", "Export structure", "Export 3D model"].map { title in
                        let command = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
                        return command.convert(command.bounds, to: host)
                    }
                    if fileFrames.isEmpty { fileFrames = frames } else { XCTAssertEqual(frames, fileFrames) }
                    XCTAssertTrue(frames.allSatisfy(host.bounds.contains))
                })
        }
        _ = try await loadedLayout(
            JigsawPanel(session: session, maximumHeight: 320).hoverHints().frame(width: 320, height: 320, alignment: .topLeading),
            size: CGSize(width: 320, height: 320), name: "jigsaw-fixed-commands",
            inspect: { host in
                for title in ["New variation", "Repeat seed", "Stop generation", "Copy result details"] {
                    let command = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
                    XCTAssertLessThan(command.convert(command.bounds, to: host).minY, 53)
                }
            })
        _ = try await loadedLayout(
            PerformanceMonitor(session: session).details.frame(width: 376, height: 420, alignment: .topLeading), size: CGSize(width: 376, height: 420),
            name: "performance-fixed-copy",
            inspect: { host in
                let copy = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix("Copy performance report\n") == true })
                XCTAssertLessThan(copy.convert(copy.bounds, to: host).minY, 44)
            })
        await session.shutdown()
    }

    func testPatternAuditNeighbouringPanelsKeepTheirContentsAndRecordNaturalSize() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        var metrics: [String: Double] = [:]
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        editing.groundModel.groundKeep = "minecraft:stone | minecraft:oak_planks"
        metrics["cleanup_height"] = try layout(
            GroundSeparationPanel(editing: editing).frame(width: 304).padding(8).background(Appearance.paper), name: "audit-cleanup"
        ).height
        metrics["creation_height"] = try layout(
            EntityCreationPanel(editing: editing, session: session, creation: EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 64)).frame(
                width: 304
            ).padding(8).background(Appearance.paper), name: "audit-create-item"
        ).height
        let column = try await editing.document.column(.init(x: 0, z: 0))
        let cow = try XCTUnwrap(column?.entities.first)
        editing.select(cow)
        session.entityTransform.reset()
        metrics["pose_height"] = try layout(EntityTransformPanel(session: session).frame(width: 304).background(Appearance.paper), name: "audit-entity-pose")
            .height
        let frame: NBT = .compound([
            "id": .string("minecraft:item_frame"), "UUID": .ints([1, 2, 3, 4]), "Facing": .byte(5), "ItemRotation": .byte(2), "TileX": .int(2),
            "TileY": .int(3), "TileZ": .int(2), "Pos": .list(type: 6, [.double(2.03125), .double(3.5), .double(2.5)]),
        ])
        editing.select(try XCTUnwrap(WorldEntity.read(.list(type: 10, [frame])).first))
        session.entityTransform.reset()
        metrics["attachment_height"] = try layout(
            EntityTransformPanel(session: session).frame(width: 248).background(Appearance.paper), name: "audit-attached-pose"
        ).height
        _ = try await loadedLayout(
            EntityTransformPanel(session: session).frame(width: 248).background(Appearance.paper), size: CGSize(width: 248, height: 84),
            name: "audit-attached-pose",
            inspect: { host in
                let targets = self.reviewHintTargets(host)
                var turns: [CGRect] = []
                for axis in AxisPresentation.names {
                    @MainActor func rect(_ prefix: String) throws -> CGRect {
                        let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true })
                        return target.convert(target.bounds, to: host)
                    }
                    let field = try rect("Position · " + axis)
                    let minus = try rect("Rotate −90° around " + axis + "\n")
                    let plus = try rect("Rotate +90° around " + axis + "\n")
                    XCTAssertEqual(field.width, (248 - 24) / 3, accuracy: 1, axis)
                    XCTAssertEqual(minus.width, 28, accuracy: 0.1, axis)
                    XCTAssertEqual(plus.width, 28, accuracy: 0.1, axis)
                    turns += [minus, plus]
                    XCTAssertEqual(minus.minY, plus.minY, accuracy: 1, axis)
                }
                XCTAssertEqual((turns[0].minX + turns[5].maxX) / 2, 124, accuracy: 1)
                for pair in zip(turns, turns.dropFirst()) { XCTAssertEqual(pair.1.minX - pair.0.maxX, 4, accuracy: 1) }
            })
        editing.clear()
        for (index, id) in ["stone", "dirt", "oak_planks", "glass", "cobblestone", "sand"].enumerated() {
            _ = try await editing.document.fill(
                BlockSelection(.init(x: index, y: 0, z: 0), .init(x: index, y: 0, z: 0)), with: BlockState(name: "minecraft:" + id, properties: [:]), id: UUID()
            )
        }
        editing.select(BlockSelection(.zero, .init(x: 7, y: 3, z: 7)))
        await editing.waitForSelection()
        editing.projections.mode = .model
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        editing.analyzeSelection(reportStatus: false)
        await editing.waitForDataChange()
        let composition = try XCTUnwrap(editing.currentAnalysis)
        metrics["material_count"] = Double(composition.composition.materials.count)
        _ = try await loadedLayout(
            SelectionAnalysisPanel(result: composition, materials: editing.exportMaterials).padding(8).background(Appearance.paper),
            size: CGSize(width: 320, height: 320), name: "audit-selection-materials",
            inspect: { host in
                for part in editing.projections.composition?.materials ?? [] {
                    XCTAssertTrue(self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix(part.id + " · ") == true }, part.id)
                }
            })
        let palette = (0..<24).map { BlockState(name: "mod:material_\($0)", properties: [:]) }
        editing.showVirtual(
            BlockClipboard(dataVersion: 3955, size: SIMD3(24, 1, 1), palette: palette, indices: (0..<24).map(UInt32.init), objects: []), name: "Materials")
        editing.analyzeSelection(reportStatus: false)
        await editing.waitForDataChange()
        let manyMaterials = try XCTUnwrap(editing.currentAnalysis)
        _ = try await loadedLayout(
            ContentSizedScrollView(maximumHeight: 320) { SelectionAnalysisPanel(result: manyMaterials, materials: editing.exportMaterials).padding(8) }
                .background(Appearance.paper),
            size: CGSize(width: 320, height: 320), name: "audit-selection-materials-many",
            inspect: { host in
                let hints = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp() }
                XCTAssertEqual(Set(manyMaterials.composition.materials.map(\.id)), Set(palette.map(\.name)))
                XCTAssertTrue(hints.contains { $0.hasPrefix("Selection materials\n") })
            })
        _ = try await loadedLayout(
            EntityCreationPanel(
                editing: editing, session: session, creation: EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 100), expanded: true
            ).frame(
                width: 304), size: CGSize(width: 304, height: 260), name: "audit-create-invalid-count",
            inspect: { host in
                let add = try XCTUnwrap(
                    self.reviewHintTargets(host).first {
                        $0.accessibilityHelp()?.hasPrefix("Preview addition\n") == true || $0.accessibilityHelp()?.hasPrefix("Add object\n") == true
                    })
                XCTAssertTrue(add.accessibilityHelp()?.contains("Unavailable: Enter a whole number from 1 to 99.") == true)
            })
        editing.brushModel.pointerTool = .erase
        _ = try await loadedLayout(
            PointerTools(editing: editing, session: session).frame(width: 304).padding(8).background(Appearance.paper), size: CGSize(width: 320, height: 240),
            name: "audit-erase-options")
        _ = try await loadedLayout(
            PasteOptionsEditor(editing: editing, dismiss: {}).background(Appearance.paper), size: CGSize(width: 336, height: 260), name: "audit-paste-options")
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        session.players.world = scenario.world
        await session.players.loadIfNeeded()
        let chosen = await session.players.choose(scenario.player.id)
        XCTAssertTrue(chosen)
        _ = try await loadedLayout(
            PlayerSupportPanel(session: session, players: session.players, id: scenario.player.id).controls.padding(8).frame(
                width: 304, height: 112, alignment: .topLeading
            ).background(Appearance.paper), size: CGSize(width: 304, height: 112), name: "audit-player-move")
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            try JSONSerialization.data(withJSONObject: metrics, options: [.prettyPrinted, .sortedKeys]).write(
                to: URL(fileURLWithPath: directory).appendingPathComponent("neighbour-metrics.json"))
        }
        XCTAssertGreaterThan(metrics["material_count"] ?? 0, 3)
        await session.shutdown()
    }

    func testButtonAndContainerKeepNativeHelpOnTheirOwnRectangles() async throws {
        let host = NSHostingView(
            rootView: VStack {
                IconActionButton("square.3.layers.3d", title: "Slice", detail: "Show one layer.") {}
            }.padding(20).hoverHint("World · A\nDocument details").frame(width: 320, height: 200).hoverHints())
        host.frame.size = CGSize(width: 320, height: 200)
        await waitForLayout(host)
        let targets = reviewHintTargets(host)
        let icon = try XCTUnwrap(targets.first { $0.toolTip == "Slice\nShow one layer." })
        let container = try XCTUnwrap(targets.first { $0.toolTip == "World · A\nDocument details" })
        XCTAssertEqual(icon.accessibilityHelp(), icon.toolTip)
        XCTAssertEqual(container.accessibilityHelp(), container.toolTip)
        XCTAssertTrue(container.convert(container.bounds, to: host).contains(icon.convert(icon.bounds, to: host)))
        XCTAssertNil(icon.hitTest(.zero))
        XCTAssertNil(container.hitTest(.zero))
    }

    func testGlobalApplyModeAndPreviewActionsLiveBesideSaveForEveryTool() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for tool in [PointerTool.select, .paint, .erase] {
            session.choosePointerTool(tool)
            for immediate in [true, false] {
                session.setApplyImmediately(immediate)
                _ = try await loadedLayout(
                    WorkspaceToolbar(session: session, editing: editing), size: CGSize(width: 1000, height: 72),
                    name: "global-apply-\(tool.rawValue)-\(immediate)",
                    inspect: { host in
                        let targets = self.reviewHintTargets(host)
                        let mode = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(immediate ? "Apply immediately\n" : "Preview\n") == true })
                        let save = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Save structure") == true })
                        let apply = targets.first { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true }
                        let cancel = targets.first { $0.accessibilityHelp()?.hasPrefix("Cancel preview · Esc") == true }
                        let a = mode.convert(mode.bounds, to: host)
                        let d = save.convert(save.bounds, to: host)
                        XCTAssertEqual(a.minY, d.minY, accuracy: 1)
                        XCTAssertGreaterThan(d.minX, a.maxX)
                        if immediate {
                            XCTAssertNil(apply)
                            XCTAssertNil(cancel)
                        } else {
                            let apply = try XCTUnwrap(apply)
                            let cancel = try XCTUnwrap(cancel)
                            let b = apply.convert(apply.bounds, to: host)
                            let c = cancel.convert(cancel.bounds, to: host)
                            XCTAssertEqual(a.minY, b.minY, accuracy: 1)
                            XCTAssertEqual(a.minY, c.minY, accuracy: 1)
                            XCTAssertEqual(d.minX - a.maxX, 4, accuracy: 1)
                            XCTAssertEqual(b.minX - d.maxX, 4, accuracy: 1)
                            XCTAssertEqual(c.minX - b.maxX, 4, accuracy: 1)
                        }
                    })
            }
        }
        session.setApplyImmediately(false)
        editing.replacePreview(
            try .edit(RegionEdit(selection: BlockSelection(.zero, .zero), state: .air), label: "Pending erase"), accepting: editing.pendingNBTDraft)
        await editing.previewWork.wait()
        session.setApplyImmediately(true)
        XCTAssertFalse(editing.brushModel.applyImmediately)
        _ = try await loadedLayout(
            ActionBar(session: session), size: CGSize(width: ActionBar.width, height: 36), name: "global-apply-pending-preview",
            inspect: { host in
                let targets = self.reviewHintTargets(host)
                let mode = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Preview\n") == true })
                XCTAssertTrue(mode.accessibilityHelp()?.contains("pending preview") == true)
                XCTAssertNotNil(targets.first { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
                XCTAssertNotNil(targets.first { $0.accessibilityHelp()?.hasPrefix("Cancel preview · Esc") == true })
            })
        editing.cancel()
        await session.shutdown()
    }

    func testCameraReadoutHasOnePositionRowAndOneAngleRowAndSectionsStayOpen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        fixture.session.camera.position = SIMD3(-1612.6, 155.4, -407.6)
        fixture.session.camera.yaw = -86.3
        fixture.session.camera.pitch = 69.6
        fixture.session.choosePointerTool(.select)
        _ = try await loadedLayout(
            CameraCoordinates(session: fixture.session).frame(width: 240).padding(8).background(Color(red: 0.25, green: 0.45, blue: 0.7)),
            size: CGSize(width: 256, height: 70), name: "camera-compact-two-rows",
            inspect: { host in
                let targets = self.reviewHintTargets(host)
                @MainActor func rect(_ name: String) throws -> CGRect {
                    let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Camera " + name + " ·") == true })
                    return target.convert(target.bounds, to: host)
                }
                let x = try rect("X")
                let y = try rect("Y")
                let z = try rect("Z")
                let yaw = try rect("Yaw")
                let pitch = try rect("Pitch")
                XCTAssertEqual(x.minY, y.minY, accuracy: 1)
                XCTAssertEqual(y.minY, z.minY, accuracy: 1)
                XCTAssertGreaterThan(y.minX, x.minX)
                XCTAssertGreaterThan(z.minX, y.minX)
                XCTAssertEqual(yaw.minY, pitch.minY, accuracy: 1)
                XCTAssertGreaterThan(abs(yaw.minY - x.minY), 10)
            })
        fixture.session.startLooking()
        for speed in [4.0, 1024] {
            fixture.session.camera.speed = speed
            _ = try await loadedLayout(
                CameraCoordinates(session: fixture.session).frame(width: WorkspaceSelectionLayout.hudWidth).padding(8)
                    .background(Color(red: 0.25, green: 0.45, blue: 0.7)),
                size: CGSize(width: WorkspaceSelectionLayout.hudWidth + 16, height: 110), name: "camera-fly-\(Int(speed))")
        }
        _ = try await loadedLayout(
            Section("Always open") {
                Text("Nested content").hoverHint("Always visible content")
            }.padding(8), size: CGSize(width: 320, height: 80), name: "always-open-section",
            inspect: { host in
                let content = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == "Always visible content" })
                XCTAssertGreaterThan(content.visibleRect.height, 10)
            })
        await fixture.session.shutdown()
    }

    private func reviewDescendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(reviewDescendants) }

    private func textFieldValues(_ view: NSView) -> [String] {
        (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(textFieldValues)
    }

    private func reviewHintTargets(_ view: NSView) -> [HoverHintTarget] {
        if let target = view as? HoverHintTarget { return [target] }
        let chrome =
            view.window?.contentView === view
            ? (view.window?.toolbar?.items.compactMap(\.view) ?? []) + (view.window?.titlebarAccessoryViewControllers.map(\.view) ?? []) : []
        return (view.subviews + chrome).flatMap { reviewHintTargets($0) }
    }

    private func reviewCanvas(_ view: NSView) -> NSView {
        view.window?.toolbar == nil ? view : view.window?.contentView?.superview ?? view
    }

    func testHistoryUsesPanelHeightAndKeepsTheCursorVisibleAfterUndoRedoAndAppending() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entries = (1...80).map { HistoryEntry(index: $0, label: "Replace Oak Planks → Spruce Planks · Material", changedBlocks: $0) }
        session.openTools(.history)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            editing.statusModel.history = DocumentHistory(entries: entries, cursor: 80, savedCursor: 72)
            for cursor in [80, 6, 12, 72, 0] {
                _ = try await loadedLayout(
                    WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                    name: "history-height-\(Int(size.width))-\(cursor)", nativeRouting: true,
                    inspect: { host in
                        @MainActor func targets(_ view: NSView) -> [HoverHintTarget] {
                            if let hint = view as? HoverHintTarget { return [hint] }
                            return view.subviews.flatMap(targets)
                        }
                        let hints = targets(host)
                        let current = try XCTUnwrap(
                            hints.first { $0.accessibilityHelp()?.hasPrefix("History state \(cursor) · ") == true },
                            "History state \(cursor) at \(size)")
                        var ancestor = current.superview
                        while ancestor != nil && !(ancestor is NSScrollView) { ancestor = ancestor?.superview }
                        let scroll = try XCTUnwrap(ancestor as? NSScrollView)
                        let visible = scroll.contentView.convert(scroll.contentView.bounds, to: host)
                        let row = current.convert(current.bounds, to: host)
                        if cursor == 0 { XCTAssertLessThanOrEqual(visible.height, 48) } else { XCTAssertGreaterThan(visible.height, size.height - 260) }
                        XCTAssertTrue(visible.insetBy(dx: -1, dy: -1).contains(row), "\(row) outside \(visible)")
                        let clear = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Clear history…\n") == true })
                        XCTAssertTrue(host.bounds.contains(clear.convert(clear.bounds, to: host)))
                        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
                        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: cursor))
                        if cursor == 12 {
                            let before = editing.statusModel.history
                            let revision = editing.documentRevision
                            table.selectRowIndexes(IndexSet(integer: 7), byExtendingSelection: false)
                            table.scrollRowToVisible(7)
                            host.layoutSubtreeIfNeeded()
                            XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 7))
                            XCTAssertEqual(editing.statusModel.history, before)
                            XCTAssertEqual(editing.documentRevision, revision)
                        }
                    },
                    afterLayout: { _ in
                        editing.statusModel.history = DocumentHistory(entries: entries, cursor: cursor, savedCursor: 72)
                        if cursor == 72 {
                            editing.statusModel.history.entries.append(.init(index: 81, label: "Place", changedBlocks: 1))
                        }
                        if cursor == 0 { editing.statusModel.history = DocumentHistory() }
                    })
            }
        }
        await session.shutdown()
    }

    func testHistoryKeepsAnOlderRowAndItsScrollPositionUntilThatRowIsReplaced() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entries = (1...80).map { HistoryEntry(index: $0, label: "Edit \($0)", changedBlocks: $0, commandID: UUID()) }
        editing.statusModel.history = DocumentHistory(entries: entries, cursor: 80)
        _ = try await loadedLayout(
            HistoryPanel(editing: editing, maximumRowsHeight: 300).frame(width: 320),
            size: CGSize(width: 320, height: 376), name: "history-older-selection",
            afterLayout: { host in
                let table = try XCTUnwrap(self.reviewDescendants(host).compactMap { $0 as? NSTableView }.first)
                let scroll = try XCTUnwrap(table.enclosingScrollView)
                table.selectRowIndexes(IndexSet(integer: 7), byExtendingSelection: false)
                table.scrollRowToVisible(7)
                await waitForLayout(host)
                let offset = scroll.contentView.bounds.minY

                editing.statusModel.history.cursor = 67
                editing.statusModel.history.entries.append(.init(index: 81, label: "New action", changedBlocks: 1))
                await waitForLayout(host, when: { table.numberOfRows == 82 })
                XCTAssertEqual(table.selectedRow, 7)
                XCTAssertEqual(scroll.contentView.bounds.minY, offset, accuracy: 0.5)
                XCTAssertTrue(table.visibleRect.insetBy(dx: -1, dy: -1).contains(table.rect(ofRow: 7)))

                editing.statusModel.history.entries[6] = .init(index: 7, label: "Other action", changedBlocks: 1, commandID: UUID())
                await waitForLayout(host, when: { table.selectedRow == 67 })
                XCTAssertTrue(table.visibleRect.insetBy(dx: -1, dy: -1).contains(table.rect(ofRow: 67)))
            })
        await session.shutdown()
    }

    func testCompactFootersCenterOnlyTheirActions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        @MainActor func check<V: View>(_ view: V, width: CGFloat, height: CGFloat, prefixes: [String], name: String) async throws {
            _ = try await loadedLayout(
                view.hoverHints(), size: CGSize(width: width, height: height), name: name,
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let frames = try prefixes.map { prefix in
                        let target = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
                        return target.convert(target.bounds, to: host)
                    }
                    XCTAssertEqual((frames.first!.minX + frames.last!.maxX) / 2, width / 2, accuracy: 0.1)
                    for frame in frames {
                        XCTAssertEqual(frame.width, 28, accuracy: 0.1)
                        XCTAssertTrue(host.bounds.contains(frame))
                    }
                    for pair in zip(frames, frames.dropFirst()) { XCTAssertEqual(pair.1.minX - pair.0.maxX, 4, accuracy: 0.1) }
                })
        }
        try await check(
            PendingNBTDraftsPanel(session: session, drafts: editing.objectModel.drafts), width: 560, height: 320, prefixes: ["Done\n"], name: "footer-pending")
        try await check(
            IssuesSheet(log: session.issues), width: 560, height: 520, prefixes: ["Copy details\n", "Clear list\n", "Close\n"], name: "footer-issues")
        try await check(GoToSheet(session: session), width: 400, height: 300, prefixes: ["Cancel\n", "Go\n"], name: "footer-go-to")
        try await check(ControlsSheet(), width: 560, height: 500, prefixes: ["Done\n"], name: "footer-controls")
        let text = "{Health:20f,Foreign:99L}"
        let input = NBTPropertiesInputSession()
        await input.refresh(text, dataVersion: 3955)
        let property = try XCTUnwrap(input.fields.first)
        input.edit(property.text + "1", property: property)
        XCTAssertTrue(input.hasChanges)
        try await check(
            NBTPropertiesPanel(text: .constant(text), input: input, dataVersion: 3955), width: 320, height: 240, prefixes: ["Reset fields\n"],
            name: "footer-reset-fields")
        XCTAssertTrue(input.hasChanges)
        await session.shutdown()
    }

    func testPropertyNamesOnlyKeepTheQualifierWhenTwoOwnersNeedIt() async throws {
        let examples = [
            ("item", #"{id:"minecraft:item",Pos:[0d,0d,0d],Item:{id:"minecraft:diamond",count:1},Foreign:99L}"#, Set(["Name"])),
            (
                "named-item",
                #"{id:"minecraft:item",CustomName:'{"text":"Drop"}',Pos:[0d,0d,0d],Item:{id:"minecraft:diamond",count:1,components:{"minecraft:custom_name":'{"text":"Gem"}'}},Foreign:99L}"#,
                Set(["Name", "Item name"])
            ),
        ]
        for (name, text, expected) in examples {
            let input = NBTPropertiesInputSession()
            await input.refresh(text, dataVersion: 3955)
            for width in [Appearance.panelContentWidth, CGFloat(640)] {
                _ = try await loadedLayout(
                    NBTPropertiesPanel(text: .constant(text), input: input, dataVersion: 3955), size: CGSize(width: width, height: 240),
                    name: "property-names-" + name + "-\(Int(width))",
                    inspect: { host in
                        var captions: [String] = []
                        @MainActor func visit(_ view: NSView) {
                            if let hint = view as? HoverHintTarget, let help = hint.accessibilityHelp(), let first = help.split(separator: "\n").first,
                                ["Name", "Item name"].contains(String(first))
                            {
                                captions.append(String(first))
                                XCTAssertTrue(help.contains("Changes remain pending until the form is accepted."))
                            }
                            for child in view.subviews { visit(child) }
                        }
                        visit(host)
                        XCTAssertEqual(Set(captions), expected)
                        XCTAssertEqual(captions.count, expected.count)
                    })
            }
            XCTAssertFalse(input.hasChanges)
            XCTAssertEqual(try SNBT.decode(text)["Foreign"], .long(99))
        }
    }

    func testCommandIconRenderingAtBothDisplayScales() throws {
        let symbols = [
            "move.3d", "doc.on.doc", "shippingbox", "slider.horizontal.3", "paintbrush.pointed", "plus.square.on.square", "doc.on.clipboard", "viewfinder",
            "cube.transparent", "square.and.pencil", "curlybraces", "square.and.arrow.up", "shippingbox.and.arrow.backward", "trash", "sun.max", "bolt.fill",
            "eye", "carrot", "shield", "minus", "plus", "pawprint", "sparkles", "cursorarrow.motionlines", "square.dashed", "repeat",
            "arrow.uturn.backward.circle",
        ]
        for symbol in symbols { XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), symbol) }
        let sheet = VStack(alignment: .leading, spacing: 4) {
            ForEach(["Normal", "Selected", "Disabled"], id: \.self) { state in
                HStack(spacing: 4) {
                    Text(state).font(Appearance.note).frame(width: 76, alignment: .leading)
                    ForEach(symbols, id: \.self) { symbol in
                        IconActionButton(symbol, title: symbol, detail: "Rendering audit", enabled: state != "Disabled", selected: state == "Selected") {}
                    }
                }
            }
        }.padding(8).foregroundStyle(Appearance.ink).background(Appearance.paper).preferredColorScheme(.light)
        for scale in [CGFloat(1), CGFloat(2)] {
            let renderer = ImageRenderer(content: sheet)
            renderer.scale = scale
            let image = try XCTUnwrap(renderer.cgImage)
            XCTAssertGreaterThan(image.width, 600)
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                let bitmap = NSBitmapImageRep(cgImage: image)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent("command-icons-\(Int(scale))x.png"))
            }
        }
    }

    func testCompactAxisFieldsKeepLargeValuesAndAxisHelpOnOneRow() async throws {
        for width in [Appearance.panelContentWidth, CGFloat(640)] {
            let size = CGSize(width: width, height: Appearance.controlHeight)
            let row = HStack(spacing: Appearance.grid) {
                ForEach(0..<3, id: \.self) { axis in
                    TextField(
                        "", value: .constant([-30_000_000.125, -2048.5, 30_000_000.875][axis]),
                        format: .number.grouping(.never).precision(.fractionLength(0...3))
                    )
                    .modifier(PixelTextFieldAppearance(axis: axis, title: "Position"))
                }
            }.font(Appearance.note.monospaced()).hoverHints()
            _ = try await loadedLayout(
                row, size: size, name: "compact-axis-fields-\(Int(width))",
                inspect: { host in
                    var frames: [CGRect] = []
                    @MainActor func visit(_ view: NSView) {
                        if let target = view as? HoverHintTarget, let text = target.accessibilityHelp(), text.hasPrefix("Position · ") {
                            frames.append(view.convert(view.bounds, to: host))
                            XCTAssertTrue(text.contains("\n"))
                        }
                        for child in view.subviews { visit(child) }
                    }
                    visit(host)
                    XCTAssertEqual(frames.count, 3)
                    for frame in frames {
                        XCTAssertEqual(frame.height, Appearance.controlHeight, accuracy: 0.5)
                        XCTAssertGreaterThan(frame.width, 90)
                        XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
                        XCTAssertEqual(frame.minY, frames[0].minY, accuracy: 0.5)
                    }
                })
        }
    }

    func testPendingOwnersAndTemplateDiscardActionsFitTheMinimumWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let player = try PlayerSaveScenario(nested: false)
        defer { player.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        child.showWorld()
        session.players.world = player.world
        await session.players.reload()
        await session.players.choose(player.player.id)
        session.players.text = try SNBT.encode(player.updated)
        session.openTemplateFields()
        for item in ["minecraft:diamond", "minecraft:apple"] {
            session.individual.choose(item, kind: .item, in: session)
            await session.individual.waitUntilIdle()
            try XCTUnwrap(session.individual.draft).count.edit("17")
        }
        session.showScene()
        XCTAssertFalse(editing.hasUnsavedChanges)
        XCTAssertEqual(
            session.application.pendingChanges.count, 3, session.application.pendingChanges.map { $0.title + " · " + $0.detail }.joined(separator: "\n"))
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            _ = try await loadedLayout(
                WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                name: "pending-owners-\(Int(size.width))",
                inspect: { host in
                    @MainActor func targets(_ view: NSView) -> [HoverHintTarget] {
                        if let target = view as? HoverHintTarget { return [target] }
                        return view.subviews.flatMap(targets)
                    }
                    XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Structure draft") == true })
                    XCTAssertFalse(targets(host).contains { $0.accessibilityHelp()?.hasPrefix("Pending changes\n") == true })
                })
        }
        session.exit.request()
        let size = CGSize(width: 440, height: 420)
        _ = try await loadedLayout(
            ExitSheet(session: session).frame(maxHeight: size.height, alignment: .top), size: size,
            name: "exit-pending-templates-and-files",
            inspect: { host in
                @MainActor func targets(_ view: NSView) -> [HoverHintTarget] {
                    if let target = view as? HoverHintTarget { return [target] }
                    return view.subviews.flatMap(targets)
                }
                let hints = targets(host)
                for title in ["Save\n", "Quit\n", "Main menu\n"] {
                    let button = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title) == true })
                    XCTAssertTrue(host.bounds.contains(button.convert(button.bounds, to: host)))
                }
            })
        session.exit.continueEditing()
        XCTAssertEqual(session.individual.modifiedDrafts.count, 1)
        XCTAssertEqual(session.individual.draft?.identifier, "minecraft:diamond")
        await session.shutdown()
    }

    func testDataApplyAndNamedSaveStayVisibleThroughInvalidInputAndAcceptanceAtBothWindowSizes() async throws {
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let fixture = try EditorFeedbackFixture()
            defer { fixture.remove() }
            let original = try Data(contentsOf: fixture.file)
            await fixture.open()
            let session = fixture.session
            let editing = try XCTUnwrap(session.editing)
            let point = BlockPosition(x: 5, y: 1, z: 5)
            editing.choose(point, extending: false)
            await editing.waitForSelection()
            session.openDataEditor(tab: .inventory)
            await editing.waitForDataChange()
            let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
            let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
            input.choose(0, entries: [:])
            input.item = "minecraft:diamond"
            input.countText = "11"
            var saveFrame: CGRect?
            for phase in ["pending", "invalid", "applied"] {
                if phase == "invalid" { input.countText = "bad" }
                if phase != "pending" {
                    if phase == "applied" {
                        input.countText = "11"
                        editing.cancel()
                    }
                    EditorCommand.apply.perform(in: session)
                    await session.waitForDataAcceptance()
                }
                _ = try await loadedLayout(
                    WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                    name: "data-actions-\(Int(size.width))-\(phase)",
                    inspect: { host in
                        let hints = self.reviewHintTargets(host)
                        let save = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Save structure · ⌘S") == true })
                        let frame = save.convert(save.bounds, to: self.reviewCanvas(host))
                        XCTAssertTrue(self.reviewCanvas(host).bounds.contains(frame))
                        if let saveFrame { XCTAssertEqual(frame, saveFrame) } else { saveFrame = frame }
                        let apply = hints.filter {
                            $0.accessibilityHelp()?.hasPrefix("Apply\n") == true || $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true
                        }
                        XCTAssertEqual(apply.count, 1)
                        for target in apply {
                            XCTAssertTrue(self.reviewCanvas(host).bounds.contains(target.convert(target.bounds, to: self.reviewCanvas(host))))
                            if phase == "pending" {
                                XCTAssertFalse(target.accessibilityHelp()?.contains("Unavailable:") == true, target.accessibilityHelp() ?? "")
                            }
                        }
                        XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Save changes") == true })
                    },
                    afterLayout: { _ in
                        await session.waitForDataPreview()
                        await editing.waitForDataChange()
                        await editing.previewWork.wait()
                    }, contentReady: true)
                XCTAssertEqual(try Data(contentsOf: fixture.file), original)
                XCTAssertEqual(EditorCommand.save.enabled(in: session), phase == "applied")
                let contentHistory = await editing.document.history()
                XCTAssertEqual(contentHistory.entries.count, phase == "applied" ? 1 : 0)
            }
            await session.shutdown()
        }
    }

    func testIsolatedContextKeepsDataAndReturnsToSourceForSearchAndPaintAtBothWindowSizes() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1480, height: 800)] {
            var contextFrame: CGRect?
            for step in ["select", "data", "search", "paint", "resumed"] {
                let isolated = step != "search" && step != "paint"
                switch step {
                case "select":
                    session.workshop.resume()
                    child.chooseIsolateTool(.select)
                case "data":
                    child.openDataEditor(tab: .inventory)
                    XCTAssertNotNil(child.dataEditor)
                case "search":
                    child.escapeWorkspace()
                    await copy.waitForAction()
                    child.openSearch()
                case "paint": session.choosePaletteTab(.blocks)
                default: session.workshop.resume()
                }
                let active = session.workshop.activeEditor ?? session
                let title = active.documentContextTitle
                _ = try await loadedLayout(
                    WorkspaceView(session: active).frame(width: size.width, height: size.height), size: size,
                    name: "copy-context-\(Int(size.width))-" + step,
                    inspect: { host in
                        let targets = self.reviewHintTargets(host)
                        let contexts = targets.filter { $0.accessibilityHelp()?.hasPrefix("Document details\n" + title + "\n") == true }
                        let returns = targets.filter { $0.accessibilityHelp()?.hasPrefix("Return to source.nbt\n") == true }
                        XCTAssertEqual(contexts.count, 1)
                        XCTAssertEqual(returns.count, isolated ? 1 : 0)
                        if let context = contexts.first {
                            let canvas = self.reviewCanvas(host)
                            let frame = context.convert(context.bounds, to: canvas)
                            XCTAssertEqual(frame.width, 28, accuracy: 0.5)
                            XCTAssertTrue(canvas.bounds.contains(frame))
                            XCTAssertFalse(frame.intersects(host.convert(host.bounds, to: canvas)))
                            if let contextFrame {
                                XCTAssertEqual(frame.height, contextFrame.height, accuracy: 0.5)
                            } else {
                                contextFrame = frame
                            }
                        }
                    })
                XCTAssertEqual(active.isIsolatedWorkspace, isolated)
                XCTAssertTrue(child.editing === copy)
                XCTAssertTrue(session.editing === editing)
                XCTAssertFalse(copy.document === editing.document)
            }
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), bytes)
        let originalHistory = await editing.document.history()
        let copyHistory = await copy.document.history()
        XCTAssertTrue(originalHistory.entries.isEmpty)
        XCTAssertTrue(copyHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testIsolatedSelectionAndPaintPaletteKeepTheirOwnToolHighlighted() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.select(BlockSelection(.zero, .init(x: 2, y: 1, z: 2)))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        let size = CGSize(width: 1040, height: 480)
        XCTAssertEqual(child.selectedPointerTool, .select)
        _ = try await loadedLayout(WorkspaceView(session: child).frame(width: size.width, height: size.height), size: size, name: "isolated-select-minimum")
        child.chooseIsolateTool(.paint)
        XCTAssertEqual(child.editorMode, .isolate)
        XCTAssertTrue(copy.brushModel.placeBlocks)
        _ = try await loadedLayout(
            WorkspaceView(session: child).frame(width: size.width, height: size.height), size: size, name: "isolated-paint-place-minimum")
        child.choosePointerTool(.paint)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertEqual(child.selectedPointerTool, .select)
        XCTAssertTrue(session.workshop.activeEditor === child)
        child.escapeWorkspace()
        XCTAssertNil(session.workshop.activeEditor)
        session.choosePaletteTab(.entities)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "world-entity-palette-minimum")
        session.choosePointerTool(.select)
        XCTAssertNil(session.palettePrompt)
        await session.shutdown()
    }

    func testGoToRefusalFitsTheMinimumWorkspaceAndLeavesCursorVisible() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        try Deflater.encode(
            NBTWriter.encode(.compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])), gzip: true
        ).write(to: world.appendingPathComponent("level.dat"))
        let session = fixture.session
        let size = CGSize(width: 1040, height: 480)
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        XCTAssertNil(session.openingFailure, session.details)
        await session.goToObject(SIMD3(2000.5, 3.5, 2000.5))?.value
        XCTAssertTrue(session.cursorMode)
        XCTAssertNotNil(session.framingMessage)
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "goto-no-clear-view-keeps-cursor")
        await session.shutdown()
    }

    func testGroupedSearchIssuesKeepSaveAndExamplesReadableOffscreen() async throws {
        let log = IssueLog(directory: nil, mode: .off)
        log.report("Save: close this world in Minecraft before saving", code: "file.failed")
        for index in 0..<1000 {
            log.report(
                "Find · r.0.0.mca · chunk \(index%32), \(index/32): Bad NBT", code: "search.chunk.unreadable", operation: "find-1", group: "r.0.0.mca\nBad NBT")
        }
        let size = CGSize(width: 560, height: 360)
        _ = try await loadedLayout(IssuesSheet(log: log).frame(width: size.width, height: size.height), size: size, name: "issues-grouped-search-keeps-save")
    }

    func testMirrorControlsAndRefusalFitTheMinimumWorkspaceWithoutMovingApply() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 1040, height: 480)
        let sign = BlockState(name: "minecraft:rail", properties: ["shape": "north_south", "waterlogged": "false"])
        editing.retainClipboard(BlockClipboard(dataVersion: 3955, size: SIMD3(repeating: 1), palette: [sign], indices: [0], objects: []))
        editing.paste(followCursor: false)
        editing.movePreview(to: .init(x: 12, y: 1, z: 3))
        await editing.rotationWork.wait()
        await editing.previewWork.wait()
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "mirror-horizontal-default-minimum")
        let saveWarning = "The previous Save failed. Close Minecraft and retry Save."
        editing.statusModel.saveNotice = saveWarning
        editing.mirrorAxis = .y
        editing.transform(mirror: true)
        await editing.waitForAction()
        let refusal = try XCTUnwrap(editing.statusModel.actionError)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains(refusal) })
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "mirror-vertical-visible-refusal-minimum",
            inspect: { host in
                let targets = self.reviewHintTargets(host)
                XCTAssertFalse(targets.contains { $0.accessibilityHelp() == refusal })
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Issues ·") == true })
            })
        XCTAssertEqual(editing.saveNotice, saveWarning)
        editing.mirrorAxis = .x
        editing.transform(mirror: true)
        await editing.waitForAction()
        await editing.previewWork.wait()
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertEqual(editing.saveNotice, saveWarning)
        _ = try await loadedLayout(WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "mirror-corrected-minimum")
        await session.shutdown()
    }

    func testSavedMessageCannotHideAnInvalidNBTRefusalInTheEmbeddedWorkspace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .nbt)
        await editing.waitForAction()
        let context = try XCTUnwrap(session.dataEditor)
        let root = try SNBT.decode(editing.objectModel.objectNBT)
        let changed = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: root, with: .long(100)))
        editing.objectModel.objectNBT = changed
        session.applyDataEditorChanges(context)
        await session.waitForDataAcceptance()
        await editing.waitForDataChange()
        editing.save()
        await editing.waitForAcceptedWrites()
        XCTAssertNotNil(editing.statusModel.savedMessage)
        let saved = try Data(contentsOf: fixture.file)
        let history = await editing.document.history()
        editing.objectModel.objectNBT = "{not-valid"
        editing.proposeNBT()
        await editing.waitForAction()
        let refusal = try XCTUnwrap(editing.statusModel.actionError)
        let size = CGSize(width: 320, height: 480)
        _ = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context), size: size,
            name: "data-current-nbt-refusal-after-save",
            inspect: { host in
                let reason = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == refusal })
                XCTAssertGreaterThan(reason.visibleRect.height, 10)
            })
        XCTAssertTrue(context.draft(in: editing)?.isDirty == true)
        XCTAssertFalse(editing.statusModel.isDirty)
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        let refusedHistory = await editing.document.history()
        XCTAssertEqual(refusedHistory, history)
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: root, with: .long(101)))
        session.applyDataEditorChanges(context)
        await session.waitForDataAcceptance()
        await editing.waitForDataChange()
        XCTAssertNil(editing.statusModel.actionError)
        XCTAssertNil(editing.statusModel.savedMessage)
        XCTAssertTrue(editing.statusModel.isDirty)
        XCTAssertFalse(context.draft(in: editing)?.isDirty == true)
        XCTAssertEqual(try Data(contentsOf: fixture.file), saved)
        await session.shutdown()
    }

    func testQuantityLimitsFitInventoryAndIndividualAtTheMinimumPanelWidth() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        for version in [3700, 3955] {
            let root = try InventoryEditing.update(
                .compound(["id": .string("minecraft:chest")]), slot: 0, item: "minecraft:diamond", count: 1, dataVersion: version)
            let text = try SNBT.encode(root)
            let size = CGSize(width: 320, height: 480)
            _ = try await loadedLayout(
                InventoryGridPanel(text: .constant(text), dataVersion: version, materials: editing.exportMaterials).padding(8).background(Appearance.paper)
                    .frame(width: size.width, height: size.height), size: size, name: "quantity-inventory-\(version)",
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Quantity · 0…") == true })
                    XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Quantity 16\n") == true })
                    XCTAssertTrue(hints.contains { $0.accessibilityHelp()?.hasPrefix("Remove item\n") == true })
                    XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Update item\n") == true })
                })
        }
        session.openTemplateFields()
        session.individual.choose("minecraft:diamond", kind: .item, in: session)
        await session.individual.waitUntilIdle()
        session.individual.editorShown = true
        session.individual.editorTab = .properties
        let size = CGSize(width: 1040, height: 480)
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "quantity-individual-components")
        await session.shutdown()
    }

    func testLightingAndLocalPreviewActionsFitTheInspectorWithoutAWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.viewOptions.dayTime = 6000
        session.viewOptions.savedLighting = true
        _ = try await loadedLayout(SceneLightingControls(session: session).controls, size: CGSize(width: 328, height: 540), name: "lighting-continuous-sliders")
        editing.select(BlockSelection(.zero, .init(x: 7, y: 6, z: 7)))
        editing.materialModel.replaceIdentifier = "stone"
        editing.materialModel.blockIdentifier = "glass"
        editing.propose(erase: false, replace: true)
        await editing.previewWork.wait()
        _ = try await loadedLayout(
            ScrollView { EditingPanel(editing: editing, session: session) }.background(Appearance.paper).hoverHints(), size: CGSize(width: 320, height: 480),
            name: "blocks-exact-preview-actions")
        editing.cancel()
        _ = try await loadedLayout(
            ScrollView { CrashReportPanel(session: session, editing: editing) }.background(Appearance.paper), size: CGSize(width: 320, height: 480),
            name: "world-diagnostics-readable-actions")
        editing.statusModel.fileMessage = "This format cannot keep omitted cells; export it as .nbt to preserve them"
        _ = try await loadedLayout(
            ScrollView { EditingPanel(editing: editing, session: session, section: .files) }.background(Appearance.paper),
            size: CGSize(width: 320, height: 480), name: "files-visible-export-refusal")
        await session.shutdown()
    }

    func testDocumentContextDistinguishesOriginalDraftAndUnsupportedWorldWithoutWriting() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let before = try Data(contentsOf: fixture.file)
        let session = fixture.session
        let recent = try (1...6).map { index in
            let world = fixture.root.appendingPathComponent("Recent world \(index)")
            try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
            try Data().write(to: world.appendingPathComponent("level.dat"))
            return world.path
        }
        session.preferences.recentWorlds = recent
        session.catalog.refreshWorlds()
        let deadline = Date(timeIntervalSinceNow: 5)
        while session.catalog.worldShortcuts.prefix(6).map(\.url.path) != recent, Date() < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(session.catalog.worldShortcuts.prefix(6).map(\.url.path), recent)
        let welcomeSize = CGSize(width: 1040, height: 480)
        _ = try await loadedLayout(
            WorkspaceView(session: session).welcome.frame(width: welcomeSize.width, height: welcomeSize.height),
            size: welcomeSize, name: "welcome-six-recents-minimum",
            inspect: { host in
                @MainActor func targets(_ view: NSView) -> [HoverHintTarget] {
                    if let target = view as? HoverHintTarget { return [target] }
                    return view.subviews.flatMap(targets)
                }
                let hints = targets(host)
                let create = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("New structure\n") == true })
                let creation = create.convert(create.bounds, to: host)
                XCTAssertGreaterThan(creation.width, Appearance.controlHeight * 3)
                XCTAssertEqual(creation.height, Appearance.controlHeight, accuracy: 1)
                let opening = try ["Open world…", "Open structure…", "Open Jigsaw…"].map { title in
                    let control = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
                    return control.convert(control.bounds, to: host)
                }
                for (index, frame) in opening.enumerated() {
                    XCTAssertTrue(host.bounds.contains(frame))
                    XCTAssertGreaterThan(frame.width, Appearance.controlHeight * 3)
                    XCTAssertEqual(frame.midY, opening[0].midY, accuracy: 1)
                    if index > 0 { XCTAssertEqual(frame.minX - opening[index - 1].maxX, Appearance.grid, accuracy: 1) }
                }
                XCTAssertFalse(hints.contains { $0.accessibilityHelp()?.hasPrefix("Structure collection") == true })
                let actions = hints.filter { $0.accessibilityHelp()?.hasPrefix("Open Recent world ") == true }
                XCTAssertEqual(actions.count, 6)
                for action in actions {
                    XCTAssertTrue(host.bounds.contains(action.convert(action.bounds, to: host)))
                }
            }
        )
        await fixture.open()
        let editing = try XCTUnwrap(session.editing)
        let original = WorkspaceDocumentContext(session: session, editing: editing)
        XCTAssertEqual(original.title, "Structure · source.nbt")
        XCTAssertEqual(original.subtitle, "")
        _ = try await loadedLayout(original.details, size: CGSize(width: 320, height: 340), name: "document-context-original")
        editing.select(try XCTUnwrap(editing.documentBounds))
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let draft = try XCTUnwrap(child.editing)
        _ = try await loadedLayout(
            WorkspaceInspector(session: child, editing: draft, height: 480).hoverHints(), size: CGSize(width: 320, height: 480),
            name: "document-context-isolated-inspector")
        let copy = WorkspaceDocumentContext(session: child, editing: draft)
        XCTAssertEqual(copy.title, "Structure · Isolated selection.nbt")
        XCTAssertEqual(copy.subtitle, "Independent structure · Local coordinates")
        XCTAssertTrue(copy.explanation.contains("this structure"))
        _ = try await loadedLayout(copy.details, size: CGSize(width: 320, height: 380), name: "document-context-draft")
        session.workshop.returnToDocument()
        XCTAssertTrue(session.editing === editing)
        let document = WorldDocument(world: fixture.file) { _ in nil }
        let readonly = EditingSession(document: document, worldDataVersion: 4786) { _ in }
        let restricted = WorkspaceDocumentContext(session: session, editing: readonly)
        XCTAssertEqual(restricted.title, "World · source.nbt")
        XCTAssertEqual(restricted.subtitle, "View only")
        XCTAssertEqual(restricted.explanation, readonly.saveRestriction)
        _ = try await loadedLayout(restricted.details, size: CGSize(width: 320, height: 380), name: "document-context-unsupported")
        XCTAssertEqual(try Data(contentsOf: fixture.file), before)
        await readonly.finish()
        await session.shutdown()
    }

    func testIconSelectionActionsKeepInventoryVisibleAndAllCommandsReachable() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let width = Appearance.panelWidth - 16
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        let common: Set<String> = [
            "Move", "Copy · ⌘C", "Copy trimmed", "Use this block for painting", "Copy to Isolate", "Inventory", "Replace blocks", "Duplicate", "Paste · ⌘V",
            "Frame selection · F", "NBT", "Export structure", "Export 3D model", "Delete selection",
        ]
        var initialFrames: [String: CGRect] = [:]
        @MainActor func inspect(_ host: NSView, preview: Bool, isolated: Bool = false) {
            var frames: [String: CGRect] = [:]
            func visit(_ view: NSView) {
                if let hint = view as? HoverHintTarget, let help = hint.accessibilityHelp(), let title = help.split(separator: "\n").first {
                    let frame = view.convert(view.bounds, to: host)
                    let key = String(title)
                    XCTAssertNil(frames[key], key)
                    frames[key] = frame
                    XCTAssertGreaterThanOrEqual(frame.minX, -0.5, key)
                    XCTAssertLessThanOrEqual(frame.maxX, width + 0.5, key)
                    XCTAssertEqual(frame.width, Appearance.controlHeight, accuracy: 0.5, key)
                    if preview { XCTAssertTrue(help.contains("Unavailable:"), key) }
                }
                for child in view.subviews { visit(child) }
            }
            visit(host)
            XCTAssertEqual(Set(frames.keys), common)
            if let copy = frames["Copy · ⌘C"], let trimmed = frames["Copy trimmed"] {
                XCTAssertEqual(copy.minY, trimmed.minY, accuracy: 0.5)
                XCTAssertEqual(copy.maxX + Appearance.grid, trimmed.minX, accuracy: 0.5)
            }
            if preview || isolated { XCTAssertEqual(frames, initialFrames) } else { initialFrames = frames }
        }
        @MainActor func inspectInspector(_ name: String, externalModel: Bool = false, inventory: Bool = true) async throws {
            _ = try await loadedLayout(
                WorkspaceInspector(session: session, editing: editing, height: 480, initialPage: .info, externalModel: externalModel).hoverHints(),
                size: CGSize(width: 320, height: 480), name: name,
                inspect: { host in
                    let titles = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) }
                    XCTAssertEqual(titles.filter { $0 == "Frame selection · F" }.count, 1, name)
                    XCTAssertEqual(titles.filter { $0 == "Inventory" }.count, inventory ? 1 : 0, name)
                })
        }
        _ = try await loadedLayout(
            SelectionActions(editing: editing, session: session).hoverHints(), size: CGSize(width: width, height: 68), name: "selection-actions-common",
            inspect: { inspect($0, preview: false) })
        for external in [false, true] {
            try await inspectInspector("selection-inspector-one-action-\(external)", externalModel: external)
        }
        editing.materialModel.blockIdentifier = "minecraft:stone"
        editing.propose(erase: false)
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        _ = try await loadedLayout(
            SelectionActions(editing: editing, session: session).hoverHints(), size: CGSize(width: width, height: 68), name: "selection-actions-preview",
            inspect: { inspect($0, preview: true) })
        editing.cancel()
        await editing.settleCurrentAction()
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor)
        let copy = try XCTUnwrap(child.editing)
        await copy.selectionModel.information.wait()
        _ = try await loadedLayout(
            SelectionActions(editing: copy, session: child).hoverHints(), size: CGSize(width: width, height: 68), name: "selection-actions-isolated",
            inspect: { inspect($0, preview: false, isolated: true) })
        for external in [false, true] {
            try await inspectInspector("isolated-inspector-one-action-\(external)", externalModel: external)
        }
        child.showWorld()
        for height in [480.0, 650.0] {
            _ = try await loadedLayout(
                WorkspaceInspector(session: session, editing: editing, height: height).hoverHints(), size: CGSize(width: Appearance.panelWidth, height: height),
                name: "readable-inspector-\(Int(height))")
        }
        editing.clear()
        try await inspectInspector("inspector-frame-without-selection", inventory: false)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        for tool in [PointerTool.paint, .erase] {
            session.choosePointerTool(tool)
            XCTAssertEqual(session.selectedPointerTool, tool)
            try await inspectInspector("inspector-frame-" + tool.rawValue, inventory: false)
        }
        session.choosePointerTool(.select)
        editing.retainClipboard(fixture.value)
        editing.paste(followCursor: false)
        await editing.previewWork.wait()
        XCTAssertTrue(editing.preview?.isPlacement == true)
        try await inspectInspector("inspector-frame-placement", inventory: false)
        await session.shutdown()
    }

    func testScopedSaveAndCombinedDraftReviewFitWithoutAWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let player = try PlayerSaveScenario(nested: false, rich: true)
        defer { player.remove() }
        session.players.world = player.world
        await session.players.loadIfNeeded()
        await session.players.choose(player.player.id)
        session.players.text = try SNBT.encode(player.updated)
        for x in 1...3 {
            _ = editing.objectModel.drafts.install(.block(.init(x: x, y: 0, z: 0)), revision: editing.documentRevision, text: "{}", reload: false)
            editing.objectModel.drafts.blockText = "{Custom: \(x)}"
        }
        _ = try await loadedLayout(
            WorkspaceToolbar(session: session, editing: editing).frame(width: 1040, height: 36).hoverHints(), size: CGSize(width: 1040, height: 36),
            name: "save-scope-scene")
        session.openPlayerDataEditor()
        let host = NSHostingView(rootView: ActionBar(session: session).hoverHints())
        host.frame = CGRect(x: 0, y: 0, width: ActionBar.width, height: Appearance.controlHeight + Appearance.grid * 2)
        for clean in [true, false, true, false] {
            session.players.text = try SNBT.encode(clean ? player.player.player : player.updated)
            XCTAssertEqual(session.saveOwner, clean ? .document : .player(player.player.id))
            await waitForLayout(host)
            let hints = self.reviewHintTargets(host)
            let title = EditorCommand.save.title(in: session)
            let save = try XCTUnwrap(
                hints.first { $0.accessibilityHelp()?.hasPrefix(title) == true },
                "Expected \(title), found \(hints.compactMap { $0.accessibilityHelp() })")
            XCTAssertEqual(save.accessibilityHelp()?.contains("Unavailable:"), clean)
        }
        _ = try await loadedLayout(
            PendingNBTDraftsPanel(session: session, drafts: editing.objectModel.drafts), size: CGSize(width: 560, height: 320),
            name: "review-objects-and-player")
        XCTAssertEqual(editing.objectModel.drafts.dirtyCount, 3)
        XCTAssertEqual(session.players.dirtyCount, 1)
        await session.shutdown()
    }

    func testWholeWorldSearchFitsTheNarrowInspector() async throws {
        let fixture = try SaveWorldFixture()
        defer { fixture.remove() }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: fixture.world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
        session.open(fixture.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let size = CGSize(width: 320, height: 650)
        XCTAssertNil(editing.structure)
        session.openSearch()
        editing.search.scope = .wholeWorld
        editing.search.kind = .blocks
        editing.search.text = "chest"
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        XCTAssertEqual(editing.search.result?.total, 3, editing.search.status)
        _ = try await loadedLayout(
            ToolWorkspace(session: session, editing: editing, section: .search).frame(width: size.width, height: size.height), size: size,
            name: "search-whole-world-workspace")
        await session.shutdown()
    }

    func testSearchAndPlayerSupportFitTheSameNarrowInspector() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 650)
        session.openSearch()
        editing.search.text = "chest"
        editing.search.kind = .blocks
        editing.search.find(selection: nil, cells: nil, center: session.camera.position)
        await editing.search.waitUntilIdle()
        _ = try await loadedLayout(
            ToolWorkspace(session: session, editing: editing, section: .search).frame(width: size.width, height: size.height), size: size,
            name: "search-workspace")
        let scenario = try PlayerSaveScenario(nested: false, rich: true)
        defer { scenario.remove() }
        session.players.world = scenario.world
        await session.players.loadIfNeeded()
        let chosen = await session.players.choose(scenario.player.id)
        XCTAssertTrue(chosen)
        session.openPlayerDataEditor()
        let context = try XCTUnwrap(session.dataEditor)
        _ = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(width: size.width, height: size.height),
            size: size, name: "player-support-workspace")
        _ = try await loadedLayout(
            PlayerSupportPanel(session: session, players: session.players, id: scenario.player.id).controls.padding(8).frame(
                width: size.width, height: size.height, alignment: .topLeading
            ).background(Appearance.paper), size: size, name: "player-move-fixed-form")
        await session.shutdown()
    }

    func testInfoAutomaticallyAnalyzesTheCurrentSelectionWithoutKeepingThePreviousResult() async throws {
        let scenario = try SelectionAnalysisScenario()
        defer { scenario.fixture.remove() }
        await scenario.fixture.open()
        let session = scenario.fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 650)
        editing.select(scenario.a)
        await editing.waitForSelection()
        XCTAssertNil(editing.currentAnalysis)
        _ = try await loadedLayout(
            WorkspaceInspector(session: session, editing: editing, height: size.height, initialPage: .info).hoverHints(),
            size: size, name: "analyze-b-twenty-seven-gold",
            afterLayout: { host in
                XCTAssertTrue(try XCTUnwrap(editing.currentAnalysis).summary.contains("stone 8"))
                XCTAssertFalse(self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix("Analyze selection\n") == true })
                try self.saveAnalysisLayout(host, name: "analyze-a-eight-stone")
                editing.select(scenario.b)
                XCTAssertNil(editing.currentAnalysis)
                await editing.waitForSelection()
                await waitForLayout(host, when: { editing.currentAnalysis?.summary.contains("gold_block 27") == true })
                let result = try XCTUnwrap(editing.currentAnalysis)
                XCTAssertTrue(result.summary.contains("gold_block 27"), result.summary)
                XCTAssertFalse(result.summary.contains("stone 8"), result.summary)
            }, when: { _ in editing.currentAnalysis?.summary.contains("stone 8") == true })
        await session.shutdown()
    }

    private func saveAnalysisLayout(_ view: NSView, name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
    }

    func testAdvancedFillMasksStayCompactAndSeparateFromSelect() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: Appearance.panelWidth, height: 650)
        editing.select(try XCTUnwrap(editing.documentBounds))
        editing.selectionModel.thickness = 16
        for shape in SelectionShape.allCases {
            editing.selectionModel.shape = shape
            _ = try await loadedLayout(
                SelectionMaskPanel(editing: editing).padding(8).hoverHints(), size: CGSize(width: size.width, height: 130),
                name: "advanced-fill-mask-" + shape.rawValue.lowercased(),
                inspect: { host in
                    var menus = 0
                    @MainActor func inspect(_ view: NSView) {
                        let editable = (view as? NSTextField)?.isEditable == true
                        let menu = (view as? NSPopUpButton)?.titleOfSelectedItem == shape.rawValue
                        if editable || menu {
                            let rect = view.convert(view.bounds, to: host)
                            XCTAssertGreaterThanOrEqual(rect.minX, 7.5, shape.rawValue)
                            XCTAssertLessThanOrEqual(rect.maxX, size.width - 7.5, shape.rawValue)
                            XCTAssertGreaterThan(rect.width, 20, shape.rawValue)
                            if menu { menus += 1 }
                        }
                        for child in view.subviews { inspect(child) }
                    }
                    inspect(host)
                    XCTAssertEqual(menus, 1, shape.rawValue)
                })
        }
        _ = try await loadedLayout(
            WorkspaceInspector(session: session, editing: editing, height: size.height, initialPage: .info).hoverHints(), size: size,
            name: "select-analysis-without-selected-blocks",
            inspect: { host in
                let targets = self.reviewHintTargets(host)
                let titles = targets.compactMap { $0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) }
                XCTAssertFalse(titles.contains("Selected blocks"))
                XCTAssertFalse(titles.contains("Step (blocks)"))
                XCTAssertFalse(titles.contains("Shape radius"))
                XCTAssertFalse(titles.contains("Keep largest part"))
                XCTAssertFalse(titles.contains("Structure cleanup"))
                let info = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("About this selection\n") == true })
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Detailed analysis\n") == true })
                XCTAssertEqual(targets.filter { $0.accessibilityHelp()?.hasPrefix("About this selection\n") == true }.count, 1)
                XCTAssertEqual(info.bounds.height, Appearance.controlHeight, accuracy: 0.5)
            })
        await editing.waitForDataChange()
        await editing.waitForSelection()
        XCTAssertNil(session.isolateSelectionUnavailable)
        session.isolateSelection()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.activeEditor, session.issues.issues.map(\.text).joined(separator: "\n"))
        let copy = try XCTUnwrap(child.editing)
        _ = try await loadedLayout(
            WorkspaceInspector(session: child, editing: copy, height: size.height, initialPage: .cleanup).hoverHints(), size: size,
            name: "isolated-structure-cleanup",
            inspect: { host in
                let titles = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) }
                for title in ["Keep largest part", "Remove small parts", "Clean up selected blocks", "Copy with block cleanup"] {
                    XCTAssertTrue(titles.contains(title), title)
                }
                XCTAssertFalse(titles.contains("Selected blocks"))
                XCTAssertFalse(titles.contains("Step (blocks)"))
            })
        await session.shutdown()
    }

    func testInspectorIconPagesKeepTheReferenceAndCoordinatesInsideTheSamePanel() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:horse")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(entity)
        await editing.waitForSelection()
        editing.projections.mode = .sides
        let size = CGSize(width: 320, height: 650)
        for page in [InspectorPage.model, .textures, .info] {
            let result = try await loadedLayout(
                WorkspaceInspector(session: session, editing: editing, height: size.height, initialPage: page).hoverHints(), size: size,
                name: "horse-inspector-" + page.title,
                inspect: { host in
                    let titles = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp()?.split(separator: "\n").first.map(String.init) }
                    XCTAssertEqual(titles.filter { $0 == "Equipment" }.count, 1)
                    XCTAssertEqual(titles.filter { $0 == "Frame selection · F" }.count, 1)
                })
            XCTAssertEqual(result, size)
            if page == .model { XCTAssertEqual(editing.projections.mode, .model) }
        }
        editing.select(try XCTUnwrap(editing.documentBounds))
        await editing.waitForSelection()
        editing.projections.mode = .sides
        _ = try await loadedLayout(
            WorkspaceInspector(session: session, editing: editing, height: size.height, initialPage: .info).hoverHints(), size: size,
            name: "inspector-page-fallback",
            afterLayout: { _ in
                editing.select(entity)
                await editing.waitForSelection()
            }, contentReady: true)
        XCTAssertEqual(editing.projections.mode, .sides)
        await session.shutdown()
    }
    func testDisabledButtonTextKeepsItsResolvedReadableColor() async throws {
        var darkest: [Bool: CGFloat] = [:]
        for enabled in [false, true] {
            let view = Button("Save world") {}.disabled(!enabled).frame(width: 160, height: 40).background(Appearance.paper).buttonStyle(PixelButtonStyle())
            let host = NSHostingView(rootView: view.preferredColorScheme(.light))
            host.appearance = NSAppearance(named: .aqua)
            host.frame = CGRect(x: 0, y: 0, width: 160, height: 40)
            var count = 0
            var minimum = CGFloat(1)
            await waitForLayout(
                host,
                until: { bitmap in
                    count = 0
                    minimum = 1
                    for y in 0..<bitmap.pixelsHigh {
                        for x in 0..<bitmap.pixelsWide {
                            guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                            let brightness = max(pixel.redComponent, pixel.greenComponent, pixel.blueComponent)
                            if brightness < 0.7 {
                                count += 1
                                minimum = min(minimum, brightness)
                            }
                        }
                    }
                    return count > 20
                })
            XCTAssertGreaterThan(count, 20, "Save must stay readable, enabled=\(enabled)")
            darkest[enabled] = minimum
            try saveAnalysisLayout(host, name: enabled ? "save-enabled-ink" : "save-disabled-ink")
        }
        XCTAssertGreaterThan(try XCTUnwrap(darkest[false]), try XCTUnwrap(darkest[true]) + 0.1)
    }

    func testCompactIdentityKeepsActionsAndPaddingIndependentOfDescriptionLength() async throws {
        var prior: [String: CGRect]?
        for long in [false, true] {
            let title = long ? String(repeating: "Long resource name ", count: 12) : "Chest"
            let identity = SelectionIdentity(title: title, kind: "Block", detail: String(repeating: "A description. ", count: long ? 200 : 1))
            let content = VStack(spacing: Appearance.grid * 2) {
                HStack(spacing: Appearance.grid) {
                    IconActionButton("move.3d", title: "Move", detail: "Move this object") {}
                    IconActionButton("doc.on.doc", title: "Copy", detail: "Copy this object") {}
                }
                ObjectIdentityHeader(identity: identity, compact: true)
                HStack {
                    Text("3D")
                    Text("Textures")
                    Spacer(minLength: 0)
                }.frame(height: Appearance.controlHeight)
            }.padding(Appearance.panelPadding).frame(width: Appearance.panelWidth, height: 140, alignment: .top).hoverHints()
            _ = try await loadedLayout(
                content, size: CGSize(width: 320, height: 140), name: long ? "identity-long-stable" : "identity-short-stable",
                inspect: { host in
                    var frames: [String: CGRect] = [:]
                    @MainActor func visit(_ view: NSView) {
                        if let hint = view as? HoverHintTarget, let help = hint.accessibilityHelp() {
                            let frame = view.convert(view.bounds, to: host)
                            XCTAssertGreaterThanOrEqual(frame.minX, Appearance.panelPadding - 0.5)
                            XCTAssertLessThanOrEqual(frame.maxX, Appearance.panelWidth - Appearance.panelPadding + 0.5)
                            let key = help.hasPrefix(title + " · ") ? "Identity" : String(help.split(separator: "\n").first ?? "")
                            frames[key] = frame
                        }
                        for child in view.subviews { visit(child) }
                    }
                    visit(host)
                    XCTAssertEqual(frames["Identity"]?.height, Appearance.controlHeight)
                    XCTAssertNotNil(frames["Move"])
                    XCTAssertNotNil(frames["Copy"])
                    if let prior { XCTAssertEqual(frames, prior) } else { prior = frames }
                })
        }
    }

    func testNativeHelpExplainsUnavailableIconsWithoutInterceptingInput() async throws {
        let host = NSHostingView(
            rootView: HStack(spacing: 4) {
                IconActionButton("viewfinder", title: "Frame selection", detail: "Move the camera to see this object.") {}
                IconActionButton("shippingbox", title: "Inventory", detail: "Open stored items.", disabledReason: "This block has no inventory") {}
            }.padding(8).frame(width: 320, height: 240, alignment: .top).hoverHints())
        host.frame.size = CGSize(width: 320, height: 240)
        await waitForLayout(host)
        let targets = reviewHintTargets(host)
        let inventory = try XCTUnwrap(targets.first { $0.toolTip?.hasPrefix("Inventory\n") == true })
        XCTAssertEqual(inventory.toolTip, "Inventory\nOpen stored items.\nUnavailable: This block has no inventory")
        XCTAssertEqual(inventory.accessibilityHelp(), inventory.toolTip)
        XCTAssertGreaterThan(inventory.bounds.width, 20)
        XCTAssertGreaterThan(inventory.bounds.height, 20)
        XCTAssertNil(inventory.hitTest(.zero))
        let frame = try XCTUnwrap(targets.first { $0.toolTip?.hasPrefix("Frame selection\n") == true })
        XCTAssertEqual(frame.toolTip, "Frame selection\nMove the camera to see this object.")
        XCTAssertEqual(frame.accessibilityHelp(), frame.toolTip)
    }
    func testUnavailableDataDoesNotRestartInspectionAfterEveryFailure() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 480)
        editing.choose(.init(x: 1000, y: 1, z: 1000), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        var changes = 0
        let result = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context)
                .frame(width: size.width, height: size.height).onChange(of: editing.busy) { _, _ in changes += 1 },
            size: size, name: "unavailable-data-stable",
            inspect: { _ in
                XCTAssertFalse(editing.busy)
                XCTAssertLessThanOrEqual(changes, 2)
            },
            afterLayout: { host in
                editing.inspectBlock(reload: false)
                await editing.waitForAction()
                await waitForLayout(host)
            }, contentReady: true)
        XCTAssertEqual(result, size)
        XCTAssertEqual(context.identity(in: session).title, "Unavailable block")
        XCTAssertNil(editing.blockInspection)
        await session.shutdown()
    }

    func testNarrowDataEditorKeepsObjectIdentityAndPreviewAcceptanceVisible() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 600)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.dataEditor)
        for tab in DataEditorTab.allCases {
            var value = context
            value.tab = tab
            let result = try await loadedLayout(
                DataWorkspace(session: session, editing: editing, players: session.players, context: value).frame(width: size.width, height: size.height),
                size: size, name: "narrow-data-" + tab.rawValue,
                inspect: { host in
                    let title = value.identity(in: session).title
                    let identity = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix(title + " · ") == true })
                    let rect = identity.convert(identity.bounds, to: host)
                    XCTAssertGreaterThanOrEqual(rect.minX, Appearance.panelPadding)
                    XCTAssertLessThanOrEqual(rect.maxX, size.width - Appearance.panelPadding)
                    XCTAssertEqual(rect.height, Appearance.controlHeight)
                })
            XCTAssertEqual(result, size)
        }
        let original = try SNBT.decode(editing.objectModel.objectNBT)
        editing.objectModel.objectNBT = try SNBT.encode(NBTPath(components: [.key("CustomChest")]).replacing(in: original, with: .long(100)))
        editing.proposeNBT()
        await editing.waitForAction()
        XCTAssertNotNil(editing.preview, editing.statusModel.message)
        let preview = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(width: size.width, height: size.height),
            size: size, name: "narrow-data-preview")
        XCTAssertEqual(preview, size)
        editing.cancel()
        await editing.settleCurrentAction()
        session.closeDataEditor()
        session.openTemplateFields()
        session.individual.choose("minecraft:diamond", kind: .item, in: session)
        await session.individual.waitUntilIdle()
        session.individual.editorShown = true
        session.individual.editorTab = .inventory
        let template = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: session.individual).frame(width: size.width, height: size.height), size: size,
            name: "narrow-template-inventory")
        XCTAssertEqual(template, size)
        await session.shutdown()
    }

    func testDraftContextNeverAddsABannerOrChangesTheCanvasHeight() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let size = CGSize(width: 1040, height: 684)
        func viewport(_ view: NSView) -> MetalViewport? {
            if let value = view as? MetalViewport { return value }
            return view.subviews.lazy.compactMap(viewport).first
        }
        func split(_ view: NSView) -> NSSplitView? {
            if let value = view as? NSSplitView { return value }
            return view.subviews.lazy.compactMap(split).first
        }
        var baseline: CGSize?
        for state in ["world", "draft", "return"] {
            if state == "draft" {
                session.workshop.createEmpty()
                await session.workshop.waitUntilReady()
            }
            if state == "return" { session.workshop.returnToDocument() }
            let result = try await loadedLayout(
                WorkshopContainer(session: session).frame(width: size.width, height: size.height), size: size, name: "stable-context-" + state
            ) { host in
                let canvas = try XCTUnwrap(viewport(host))
                let panes = try XCTUnwrap(split(host))
                let panel = try XCTUnwrap(panes.arrangedSubviews.last)
                XCTAssertEqual(canvas.bounds.height, size.height)
                XCTAssertEqual(canvas.bounds.width + panel.frame.width + panes.dividerThickness, size.width, accuracy: 0.5)
                if let baseline { XCTAssertEqual(canvas.bounds.size, baseline) } else { baseline = canvas.bounds.size }
            }
            XCTAssertEqual(result, size)
        }
        await session.shutdown()
    }

    func testNativeCanvasKeepsItsFrameWhileDataAndPaintReplaceTheFixedInspector() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        let camera = InterfaceCameraPosition(session.camera.position)
        func viewport(_ view: NSView) -> MetalViewport? {
            if let value = view as? MetalViewport { return value }
            return view.subviews.lazy.compactMap(viewport).first
        }
        for width in [1040.0, 1440.0] {
            let size = CGSize(width: width, height: 650)
            for mode in ["Info", "Properties", "NBT", "Paint"] {
                session.closeDataEditor()
                session.choosePointerTool(.select)
                if mode == "Properties" { session.openDataEditor() }
                if mode == "NBT" { session.openDataEditor(tab: .nbt) }
                if mode == "Paint" { session.choosePointerTool(.paint) }
                let result = try await loadedLayout(
                    WorkspaceOverlays(session: session, editing: editing).frame(width: size.width, height: size.height), size: size,
                    name: "fixed-canvas-\(Int(width))-\(mode)"
                ) { host in
                    let canvas = try XCTUnwrap(viewport(host))
                    XCTAssertEqual(canvas.convert(canvas.bounds, to: host), CGRect(origin: .zero, size: size))
                    XCTAssertEqual(canvas.bounds.size, size)
                }
                XCTAssertEqual(result, size)
                XCTAssertEqual(session.camera.position, camera.value)
            }
        }
        let browser = ResourceBrowserSession(materials: editing.exportMaterials, kind: "entity")
        browser.search = "pig"
        await browser.update()
        XCTAssertTrue(browser.content?.entries.contains { $0.id == "minecraft:pig" } == true)
        XCTAssertNotNil(browser.images["minecraft:pig"])
        let size = CGSize(width: 320, height: 360)
        let results = try await loadedLayout(
            ResourceBrowser(browser: browser, selected: "", embedded: true, choose: { _ in }).frame(width: size.width, height: size.height), size: size,
            name: "visible-pig-results")
        XCTAssertEqual(results, size)
        await session.shutdown()
    }

    func testInventoryChoicesKeepEmptyAndPendingItemsInWorkspaceAndIsolate() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session
        let original = try XCTUnwrap(root.editing)
        let materials = try TestResources.materials()
        var session = root
        var editing = original
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForAction()
        let sourceDraft = try XCTUnwrap(editing.objectModel.drafts.current(.block(point)))
        let size = CGSize(width: 1040, height: 480)
        let empty = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height),
            size: size, name: "inventory-choose-empty-item")
        XCTAssertEqual(empty, size)
        XCTAssertFalse(editing.objectModel.drafts.isDirty)
        session.isolateSelection()
        await root.workshop.waitUntilReady()
        session = try XCTUnwrap(root.workshop.activeEditor)
        editing = try XCTUnwrap(session.editing)
        editing.choose(.zero, extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .inventory)
        await editing.waitForDataChange()
        XCTAssertTrue(session.isIsolatedWorkspace)
        XCTAssertNotNil(editing.isolation)
        XCTAssertNil(original.isolation)
        let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(.zero)))
        XCTAssertNotEqual(draft.id, sourceDraft.id)
        let context = try XCTUnwrap(session.dataEditor)
        let input = draft.inventory.editor(key: "Items", path: [], dataVersion: 3955)
        input.item = "minecraft:stone"
        input.count = 64
        let pending = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height),
            size: size, name: "inventory-chosen-item-before-save",
            afterLayout: { _ in
                await session.waitForDataPreview()
                await editing.waitForDataChange()
                await editing.previewWork.wait()
            }, contentReady: true)
        XCTAssertEqual(pending, size)
        XCTAssertNotNil(editing.preview)
        XCTAssertTrue(editing.objectModel.drafts.isDirty)
        XCTAssertFalse(original.objectModel.drafts.isDirty)
        let documentHistory = await editing.document.history()
        XCTAssertTrue(documentHistory.entries.isEmpty)
        XCTAssertEqual(input.item, "minecraft:stone")
        XCTAssertEqual(input.count, 64)
        let narrowSize = CGSize(width: 320, height: 480)
        let narrow = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(
                width: narrowSize.width, height: narrowSize.height
            ).background(Appearance.paper), size: narrowSize, name: "inventory-choose-item-narrow")
        XCTAssertEqual(narrow, narrowSize)
        let player = try PlayerSaveScenario(nested: false, rich: true)
        defer { player.remove() }
        let playerText = try SNBT.encode(player.player.player)
        let playerInput = InventoryInputSession()
        let playerSize = CGSize(width: 720, height: 360)
        let playerLayout = try await loadedLayout(
            ScrollView {
                InventoryGridPanel(text: .constant(playerText), dataVersion: 3955, key: "Inventory", player: true, materials: materials, input: playerInput)
            }.frame(width: playerSize.width, height: playerSize.height).background(Appearance.paper), size: playerSize, name: "inventory-player-choose-item")
        XCTAssertEqual(playerLayout, playerSize)
        let browser = ResourceBrowserSession(materials: materials, kind: "item")
        browser.search = "Diamond"
        let browserSize = CGSize(width: 416, height: 496)
        let catalogue = try await loadedLayout(
            ResourceBrowser(browser: browser, selected: "minecraft:stone", choose: { _ in }), size: browserSize, name: "inventory-item-catalogue")
        XCTAssertEqual(catalogue.width, browserSize.width)
        XCTAssertGreaterThan(catalogue.height, 100)
        XCTAssertLessThanOrEqual(catalogue.height, browserSize.height)
        await root.shutdown()
    }

    func testFriendlyPropertiesAndDirectBuildingFitTheMinimumWorkspace() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities!)).first)
        editing.select(entity)
        session.openDataEditor()
        await editing.settleCurrentAction()
        var root = try SNBT.decode(editing.objectModel.entitiesNBT)
        guard case .compound(var fields) = root["Entities"]?.items.first else { return XCTFail("Entity") }
        fields["Health"] = .float(20)
        root = .compound(["Entities": .list(type: 10, [.compound(fields)])])
        editing.objectModel.entitiesNBT = try SNBT.encode(root)
        let context = try XCTUnwrap(session.dataEditor)
        let size = CGSize(width: 1040, height: 480)
        let actual = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "friendly-object-properties")
        XCTAssertEqual(actual, size)
        let largeSize = CGSize(width: 320, height: 650)
        let large = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(
                width: largeSize.width, height: largeSize.height
            ), size: largeSize, name: "friendly-object-properties-tall-panel")
        XCTAssertEqual(large, largeSize)
        editing.objectModel.drafts.discard()
        session.closeDataEditor()
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor)
        let building = try XCTUnwrap(child.editing)
        let builderSize = CGSize(width: 320, height: 650)
        let dockSize = CGSize(width: Appearance.minimumWorkspaceWidth, height: 36)
        var modeFrames: [CGRect] = []
        for immediate in [true, false] {
            building.setApplyImmediately(immediate)
            let suffix = immediate ? "immediate" : "preview"
            let builder = try await loadedLayout(
                WorkspaceInspector(session: child, editing: building, height: 650).hoverHints(),
                size: builderSize, name: "direct-structure-building-" + suffix,
                inspect: { host in
                    @MainActor func find(_ view: NSView) -> HoverHintTarget? {
                        if let target = view as? HoverHintTarget, target.accessibilityHelp()?.hasPrefix(immediate ? "Apply immediately\n" : "Preview\n") == true
                        {
                            return target
                        }
                        return view.subviews.lazy.compactMap { find($0) }.first
                    }
                    XCTAssertNil(find(host))
                })
            XCTAssertEqual(builder, builderSize)
            for looking in [false, true] {
                child.chooseSceneLook(looking)
                let dock = try await loadedLayout(
                    WorkspaceToolbar(session: child, editing: building).frame(width: dockSize.width, height: dockSize.height), size: dockSize,
                    name: (looking ? "visible-fly-mode-" : "visible-edit-mode-") + suffix,
                    inspect: { host in
                        let target = try XCTUnwrap(
                            self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix(immediate ? "Apply immediately\n" : "Preview\n") == true })
                        let rect = target.convert(target.bounds, to: host)
                        XCTAssertEqual(rect.width, Appearance.controlHeight, accuracy: 0.5)
                        XCTAssertTrue(host.bounds.contains(rect))
                        modeFrames.append(rect)
                    })
                XCTAssertEqual(dock, dockSize)
            }
        }
        XCTAssertEqual(modeFrames.first, modeFrames.last)
        await session.shutdown()
    }

    func testOversizedPreviewExplainsTheLimitInsideTheNarrowCanvasAndRecovers() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let selection = BlockSelection(.init(x: 368, y: 82, z: 152), .init(x: 46, y: -64, z: 340))
        XCTAssertEqual(selection.volume, 8_973_909)
        editing.projections.shown = true
        editing.projections.update(.init(selection: selection))
        await editing.projections.waitUntilIdle()
        XCTAssertNil(editing.projections.model)
        XCTAssertFalse(editing.projections.running)
        XCTAssertTrue(editing.projections.status.contains(selection.volume.formatted()))
        XCTAssertTrue(editing.projections.status.contains(SelectionModel.cellLimit.formatted()))
        XCTAssertTrue(editing.projections.status.contains("A/B"))
        let size = try layout(ProjectionPanel(projections: editing.projections, session: session, compact: true), name: "oversized-selection-preview")
        XCTAssertEqual(size.width, ProjectionPanel.width)
        editing.projections.update(.init(selection: .init(.zero, .zero)))
        await editing.projections.waitUntilIdle()
        XCTAssertNotNil(editing.projections.model)
        XCTAssertFalse(editing.projections.status.contains("too large"))
        await session.shutdown()
    }

    func testCompactInspectorAndDirectPaletteFitOffscreen() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let materials = try TestResources.materials()
        let session = fixture.session
        session.open(fixture.file, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        editing.choose(.init(x: 1, y: 0, z: 1), extending: false)
        await editing.selectionModel.information.wait()
        editing.projections.mode = .model
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        let inspector = try layout(
            WorkspaceInspector(session: session, editing: editing, height: 650), name: "compact-block-inspector")
        XCTAssertEqual(inspector, CGSize(width: Appearance.panelWidth, height: 650))
        let bounds = try layout(SelectionBoundsPanel(editing: editing, compact: true), name: "compact-selection-coordinates")
        XCTAssertEqual(bounds.height, 28)
        editing.select(.init(.zero, .init(x: 15, y: 7, z: 7)))
        XCTAssertEqual(try layout(SelectionBoundsPanel(editing: editing, compact: true), name: "compact-selection-two-corners").height, 60)
        XCTAssertLessThan(try layout(BlockRotationPanel(editing: editing), name: "compact-block-rotation").height, 120)
        _ = try await loadedLayout(ScenePalette(session: session), size: CGSize(width: 416, height: 540), name: "direct-scene-palette")
        editing.brushModel.brushShape = .cylinder
        for tool in [PointerTool.paint, .erase] {
            session.choosePointerTool(tool)
            _ = try await loadedLayout(
                PointerTools(editing: editing, session: session).padding(8).background(Appearance.paper), size: CGSize(width: 320, height: 240),
                name: "brush-details-" + tool.rawValue,
                inspect: { host in
                    let hints = self.reviewHintTargets(host).compactMap { $0.accessibilityHelp() }
                    for title in ["Operation", "Place blocks", "Replace blocks"] { XCTAssertFalse(hints.contains { $0.hasPrefix(title) }) }
                    XCTAssertEqual(hints.filter { $0.hasPrefix("Brush size") }.count, tool == .erase ? 1 : 0)
                    XCTAssertEqual(hints.filter { $0.hasPrefix("Build plane Y") }.count, tool == .paint ? 1 : 0)
                    XCTAssertTrue(hints.contains { $0.hasPrefix("Brush shape") })
                    XCTAssertTrue(hints.contains { $0.hasPrefix("Brush axis") })
                    XCTAssertTrue(hints.contains { $0.hasPrefix("Brush height") })
                    @MainActor func choices(_ view: NSView) -> [NSPopUpButton] {
                        (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(choices)
                    }
                    let shape = try XCTUnwrap(choices(host).first { $0.titleOfSelectedItem == "Cylinder" })
                    let measurement = NSPopUpButton(frame: .zero, pullsDown: false)
                    measurement.font = shape.font
                    measurement.bezelStyle = shape.bezelStyle
                    measurement.controlSize = shape.controlSize
                    measurement.addItem(withTitle: "Cylinder")
                    XCTAssertGreaterThanOrEqual(shape.bounds.width, measurement.intrinsicContentSize.width)
                    XCTAssertTrue(host.bounds.insetBy(dx: 7, dy: 7).contains(shape.convert(shape.bounds, to: host)))
                    if tool == .paint {
                        @MainActor func fields(_ view: NSView) -> [NSTextField] {
                            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
                        }
                        let material = try XCTUnwrap(fields(host).first { $0.placeholderString == "Name or ID" })
                        let plane = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix("Build plane Y") == true })
                        let planeField = try XCTUnwrap(fields(host).first { $0.stringValue == String(editing.buildPlaneY ?? editing.editingBounds!.lower.y) })
                        let materialFrame = material.convert(material.bounds, to: host)
                        let planeFrame = planeField.convert(planeField.bounds, to: host)
                        XCTAssertEqual(materialFrame.midY, planeFrame.midY, accuracy: 2)
                        XCTAssertLessThanOrEqual(materialFrame.maxX, planeFrame.minX)
                        XCTAssertTrue(host.bounds.contains(plane.convert(plane.bounds, to: host)))
                    }
                })
        }
        let equipment =
            "{id:'minecraft:zombie',HandItems:[{id:'minecraft:diamond_sword',count:1},{}],ArmorItems:[{},{},{},{id:'minecraft:diamond_helmet',count:1}]}"
        _ = try await loadedLayout(
            InventoryGridPanel(text: .constant(equipment), dataVersion: 3955, materials: materials, entityEquipment: true).padding(8).background(
                Appearance.paper), size: CGSize(width: 320, height: 380), name: "entity-equipment-slots")
        await session.shutdown()
    }
    func testQuarantinedRecordsAndRawNBTFitTheIssuesPanelOffscreen() async throws {
        let fixture = try QuarantineWorkflowFixture()
        defer { fixture.remove() }
        let editing = EditingSession(document: fixture.document()) { _ in }
        let size = CGSize(width: 720, height: 410)
        let actual = try await loadedLayout(
            QuarantineRecordsPanel(editing: editing, center: SaveWorldFixture.first, preview: {}).frame(width: size.width, height: size.height).background(
                Appearance.paper), size: size, name: "issues-quarantined-records",
            when: { host in
                let hints = self.reviewHintTargets(host)
                return hints.contains { $0.accessibilityHelp()?.contains("nan") == true }
                    && hints.contains { $0.accessibilityHelp()?.hasPrefix("Preview removal\n") == true }
            })
        XCTAssertEqual(actual, size)
        try fixture.verifyOriginal()
        await editing.finish()
    }

    func testVisualResourceBrowserFitsAndLoadsItsIconGrid() async throws {
        let materials = try TestResources.materials()
        let browser = ResourceBrowserSession(materials: materials, kind: "block")
        browser.search = "wool"
        await browser.update()
        XCTAssertFalse(browser.images.isEmpty)
        let size = CGSize(width: 416, height: 496)
        let actual = try await loadedLayout(
            ResourceBrowser(browser: browser, selected: "minecraft:white_wool", choose: { _ in }), size: size, name: "visual-resource-browser",
            contentReady: true)
        XCTAssertEqual(actual.width, size.width)
        XCTAssertGreaterThanOrEqual(actual.height, Appearance.controlHeight * 2 + 48)
        XCTAssertLessThanOrEqual(actual.height, size.height)
    }

    func testSaveRestrictionsFitTheMinimumWindowWithoutHidingTheirAction() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let document = WorldDocument(world: fixture.file) { _ in nil }
        let editing = EditingSession(document: document, worldDataVersion: 4786) { _ in }
        let message = try XCTUnwrap(editing.saveRestriction)
        let size = CGSize(width: 1040 - Appearance.panelWidth * 2, height: Appearance.controlHeight)
        let actual = try await loadedLayout(
            SaveRestrictionNotice(message: message, export: {}, canExport: true).frame(width: size.width), size: size, name: "world-save-restriction-minimum",
            contentReady: true)
        XCTAssertEqual(actual, size)
        let profile = try PlayerSaveScenario(nested: false)
        defer { profile.remove() }
        let source = profile.player
        let future = PlayerData(
            id: source.id, name: source.name, file: source.file, world: source.world, nested: source.nested, root: source.root, player: source.player,
            digest: source.digest, dataVersion: 4786)
        let profileSize = CGSize(width: 476, height: Appearance.controlHeight)
        let profileActual = try await loadedLayout(
            SaveRestrictionNotice(message: try XCTUnwrap(playerSaveRestriction(for: future))).frame(width: profileSize.width), size: profileSize,
            name: "profile-save-restriction-minimum", contentReady: true)
        XCTAssertEqual(profileActual, profileSize)
        await editing.finish()
    }

    func testSaveFailureReasonAndSelectionExportFitTheMinimumSceneWidth() async throws {
        let size = CGSize(width: 1040 - Appearance.panelWidth * 2, height: 100)
        for (name, message) in [("locked", "Close this world in Minecraft before saving"), ("conflict", "The world changed at -53, 33; no files were saved")] {
            let actual = try await loadedLayout(
                SaveRestrictionNotice(message: message, export: {}, canExport: true, showsMessage: true).frame(width: size.width, height: size.height),
                size: size, name: "save-visible-" + name,
                inspect: { host in
                    @MainActor func targets(_ view: NSView) -> [HoverHintTarget] {
                        if let target = view as? HoverHintTarget { return [target] }
                        return view.subviews.flatMap(targets)
                    }
                    let hints = targets(host)
                    let action = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Export selection\n") == true })
                    XCTAssertTrue(action.accessibilityHelp()?.contains("The source world and its files stay unchanged.") == true)
                    XCTAssertTrue(hints.contains { $0.accessibilityHelp() == "Why saving is unavailable\n" + message })
                    XCTAssertTrue(host.bounds.insetBy(dx: -1, dy: -1).contains(action.convert(action.bounds, to: host)))
                    XCTAssertEqual(action.bounds.width, 28)
                    XCTAssertEqual(action.bounds.height, 28)
                }, contentReady: true)
            XCTAssertEqual(actual, size)
        }
    }

    func testApplyRejectionIsVisibleWithoutMovingTheMinimumWorkspaceActions() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let level: NBT = .compound(["Data": .compound(["DataVersion": .int(3955), "SpawnX": .int(8), "SpawnY": .int(30), "SpawnZ": .int(8)])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", world.appendingPathComponent("logs").path]))
        session.open(world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        session.startSelecting()
        let editing = try XCTUnwrap(session.editing, session.details)
        let size = CGSize(width: 1040, height: 480)
        editing.retainClipboard(
            BlockClipboard(
                dataVersion: 3955, size: SIMD3(repeating: 1), palette: [BlockState(name: "minecraft:glass", properties: [:])], indices: [0], objects: []))
        for catalog in [false, true] {
            session.choosePointerTool(catalog ? .paint : .select)
            editing.paste(followCursor: false)
            var frames: [[CGRect]] = []
            for (name, target) in [
                ("ready", BlockPosition(x: 1, y: 1, z: 1)), ("missing", .init(x: 512, y: 1, z: 1)), ("below", .init(x: 1, y: -65, z: 1)),
                ("above", .init(x: 1, y: 320, z: 1)), ("corrected", .init(x: 1, y: 1, z: 1)),
            ] {
                editing.movePreview(to: target)
                await editing.previewWork.wait()
                _ = try await loadedLayout(
                    WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                    name: "apply-" + (catalog ? "catalog-" : "") + name,
                    inspect: { host in
                        let buttons = self.reviewHintTargets(host).filter { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true }
                        XCTAssertEqual(buttons.count, 1)
                        frames.append(buttons.map { $0.convert($0.bounds, to: self.reviewCanvas(host)) })
                        for frame in frames.last ?? [] { XCTAssertTrue(self.reviewCanvas(host).bounds.insetBy(dx: -1, dy: -1).contains(frame)) }
                    })
            }
            for frame in frames { XCTAssertEqual(frame, frames.first) }
        }
        await session.shutdown()
    }

    func testTerrainOperationsAreVisibleAndKeepApplyFixedInTheMinimumInspector() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 1040, height: 480)
        session.choosePointerTool(.paint)
        editing.setApplyImmediately(false)
        editing.brushModel.brushWidth = 5
        editing.brushModel.terrainTargetY = 2
        var actionFrames: [[CGRect]] = []
        var levelBehaviorFrame: CGRect?
        @MainActor func numberControls(_ view: NSView) -> [NSControl] {
            if let field = view as? NSTextField, field.isEditable { return [field] }
            if let stepper = view as? NSStepper { return [stepper] }
            return view.subviews.flatMap(numberControls)
        }
        @MainActor func hints(_ view: NSView) -> [HoverHintTarget] {
            (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
        }
        let operations: [TerrainOperation?] = [nil] + TerrainOperation.allCases.map { $0 }
        for operation in operations {
            session.choosePointerTool(operation == nil ? .paint : .terrain)
            if let operation { editing.brushModel.terrainOperation = operation }
            let name = (operation?.rawValue ?? "Paint").lowercased()
            _ = try await loadedLayout(
                WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "brush-operation-" + name,
                inspect: { host in
                    let targets = hints(host)
                    let modes = targets.filter { $0.accessibilityHelp()?.hasPrefix("Terrain operation\n") == true }
                    XCTAssertEqual(modes.count, operation == nil ? 0 : 1)
                    if let mode = modes.first {
                        XCTAssertTrue(host.bounds.contains(mode.convert(mode.bounds, to: host)))
                        for title in ["Raise", "Lower", "Level", "Smooth"] { XCTAssertTrue(mode.accessibilityHelp()?.contains(title) == true) }
                        let footprint = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Brush footprint · ") == true })
                        XCTAssertTrue(host.bounds.contains(footprint.convert(footprint.bounds, to: host)))
                    }
                    var numericLabels = ["Brush size"]
                    if let operation { numericLabels.append(operation == .level ? "Target height · Y" : "Height change") }
                    for label in numericLabels {
                        let controls = targets.filter { $0.accessibilityHelp()?.hasPrefix(label + "\n") == true }
                        let frames = controls.map { $0.convert($0.bounds, to: host) }
                        XCTAssertEqual(frames.count, 2, label)
                        XCTAssertTrue(frames.allSatisfy { host.bounds.contains($0) }, label)
                        if frames.count == 2 {
                            XCTAssertFalse(frames[0].intersects(frames[1]), label)
                        }
                    }
                    XCTAssertEqual(targets.contains { $0.accessibilityHelp()?.hasPrefix("Place blocks\n") == true }, operation == nil)
                    XCTAssertEqual(session.editorMode, operation == nil ? .paint : .terrain)
                    if operation == .level {
                        let behavior = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix("Level behavior\n") == true })
                        levelBehaviorFrame = behavior.convert(behavior.bounds, to: host)
                    }
                })
            if operation == .level {
                editing.brushModel.terrainFill = "minecraft:dirt"
                _ = try await loadedLayout(
                    WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "brush-level-manual-subsoil",
                    inspect: { host in
                        let behavior = try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix("Level behavior\n") == true })
                        XCTAssertEqual(behavior.convert(behavior.bounds, to: host), levelBehaviorFrame)
                    })
                editing.brushModel.terrainFill = ""
            }
            guard operation == .raise || operation == .level else { continue }
            var ray = fixture.ray(8.5)
            ray.terrain = true
            editing.beginStroke(ray)
            await editing.waitForStroke()
            editing.releaseStroke()
            await editing.waitForAction()
            await editing.previewWork.wait()
            XCTAssertNotNil(editing.preview, editing.statusModel.message)
            XCTAssertTrue(EditorCommand.apply.enabled(in: session), editing.previewDetail)
            _ = try await loadedLayout(
                WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size, name: "brush-operation-" + name + "-preview",
                inspect: { host in
                    let controls = numberControls(host).compactMap { $0 as? NSTextField }
                    XCTAssertEqual(controls.count, 2)
                    XCTAssertTrue(controls.allSatisfy { !$0.isEnabled })
                    let apply = self.reviewHintTargets(host).filter { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true }
                    XCTAssertEqual(apply.count, 1)
                    actionFrames.append(apply.map { $0.convert($0.bounds, to: host) })
                })
            editing.cancel()
        }
        XCTAssertEqual(actionFrames.count, 2)
        XCTAssertEqual(actionFrames.first, actionFrames.last)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty, "Brush modes and cancelled previews must not commit document edits")
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        await session.shutdown()
    }

    func testIsolateRoomActionsFitWithAndWithoutASelection() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let original = try Data(contentsOf: fixture.file)
        await fixture.open()
        let source = fixture.session
        source.showIsolate()
        await source.workshop.waitUntilReady()
        let session = try XCTUnwrap(source.workshop.activeEditor)
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 320, height: 180)
        for selected in [false, true] {
            if selected { editing.select(.init(.zero, .init(x: 7, y: 6, z: 7))) } else { editing.clear() }
            _ = try await loadedLayout(
                IsolateRoomActions(session: session).frame(width: size.width, height: size.height), size: size,
                name: selected ? "isolate-actions-selection" : "isolate-actions-empty",
                inspect: { host in
                    @MainActor func hints(_ view: NSView) -> [HoverHintTarget] {
                        (view as? HoverHintTarget).map { [$0] } ?? view.subviews.flatMap(hints)
                    }
                    let targets = hints(host)
                    for title in ["New structure\n", "Open structure in Isolate\n", "Structure collection\n"] {
                        let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(title) == true }, title)
                        XCTAssertTrue(host.bounds.contains(target.convert(target.bounds, to: host)))
                    }
                    XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Place in ") == true })
                })
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), original)
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty, "Room controls and selection must not commit document edits")
        await source.shutdown()
    }

    func testTerrainFailureCountAndRetryFitTheMinimumWorkspaceWithoutMovingSave() async throws {
        let fixture = try TerrainFailureScenario()
        defer { fixture.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", fixture.world.appendingPathComponent("logs").path]))
        session.open(fixture.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let coordinator = try XCTUnwrap(session.coordinator, session.details)
        _ = try await waitForTerrain(coordinator)
        session.startSelecting()
        let size = CGSize(width: 1040, height: 480)
        var frames: [CGRect] = []
        for failed in [true, false] {
            if !failed {
                try fixture.repair()
                await coordinator.retry()
                _ = try await waitForTerrain(coordinator)
            }
            let expected: LoadingProgress.Outcome = failed ? .failed : .completed
            _ = try await loadedLayout(
                WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                name: failed ? "terrain-unavailable" : "terrain-retried",
                inspect: { host in
                    let hints = self.reviewHintTargets(host)
                    let save = try XCTUnwrap(hints.first { $0.accessibilityHelp()?.hasPrefix("Save world") == true })
                    frames.append(save.convert(save.bounds, to: self.reviewCanvas(host)))
                    let retry = hints.first { $0.accessibilityHelp()?.hasPrefix("Retry unavailable terrain") == true }
                    XCTAssertEqual(
                        retry != nil, failed,
                        "Published terrain state=\(String(describing: session.terrainLoading?.snapshot.outcome)), errors=\(session.terrainErrors)")
                    if let retry {
                        XCTAssertTrue(self.reviewCanvas(host).bounds.insetBy(dx: -1, dy: -1).contains(retry.convert(retry.bounds, to: self.reviewCanvas(host))))
                    }
                },
                when: { host in
                    session.terrainLoading?.snapshot.outcome == expected && (session.terrainErrors > 0) == failed
                        && self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix("Save world") == true }
                })
            XCTAssertEqual(session.terrainLoading?.snapshot.outcome, expected)
            XCTAssertEqual(session.terrainErrors > 0, failed)
            _ = try await loadedLayout(
                LoadingStatusBar(session: session), size: CGSize(width: 152, height: 28),
                name: failed ? "terrain-status-unavailable" : "terrain-status-retried",
                contentReady: true
            )
        }
        XCTAssertEqual(frames.first, frames.last)
        let editing = try XCTUnwrap(session.editing)
        let progress = LoadingProgress(name: "Save", step: LoadingStep(title: "Preparing save"))
        editing.statusModel.saveProgress = progress
        for total in [nil, 100] as [Int?] {
            let title = total == nil ? "Preparing save" : "Writing chunks"
            progress.update(LoadingStep(title: title, completed: total == nil ? 0 : 50, total: total))
            _ = try await loadedLayout(
                ActionBar(session: session), size: CGSize(width: 220, height: 28), name: total == nil ? "saving-unknown" : "saving-known",
                inspect: { host in
                    XCTAssertTrue(self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.contains(title) == true })
                }, contentReady: true)
        }
        progress.finish(.failed)
        editing.statusModel.saveNotice = "Unable to write the temporary test world"
        _ = try await loadedLayout(
            ActionBar(session: session), size: CGSize(width: 220, height: 28), name: "save-error",
            inspect: { host in
                XCTAssertTrue(self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.contains("Unable to write the temporary test world") == true })
            }, contentReady: true)
        _ = try await loadedLayout(
            OpeningProgressNotice(session: session).frame(width: 320, height: 160), size: CGSize(width: 320, height: 160), name: "opening-progress-notice",
            contentReady: true)
        await session.shutdown()
    }

    func testSaveFeedbackKeepsTheMinimumWorkspaceAndDockActionsFixed() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 1040, height: 480)
        session.startSelecting()
        var frames: [CGRect] = []
        for failed in [false, true] {
            editing.statusModel.saveNotice = failed ? "Close this world in Minecraft before saving" : nil
            _ = try await loadedLayout(
                WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                name: failed ? "save-workspace-locked" : "save-workspace-clean",
                inspect: { host in
                    let save = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix("Save structure") == true })
                    frames.append(save.convert(save.bounds, to: self.reviewCanvas(host)))
                })
        }
        XCTAssertEqual(frames.first, frames.last)
        await session.shutdown()
    }

    func testPendingDraftReviewAndWorkspaceStatusFitTheFixedPanels() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let drafts = editing.objectModel.drafts
        _ = drafts.install(.block(BlockPosition(x: -30_000_000, y: -2048, z: 30_000_000)), revision: 0, text: "{}", reload: false)
        drafts.blockText = "{Changed: 1}"
        _ = drafts.install(
            .entities(SelectionRequest(selection: BlockSelection(.zero, BlockPosition(x: 16, y: 255, z: 16)))), revision: 0, text: "{}", reload: false)
        drafts.entityText = "{Entities: []}"
        let size = CGSize(width: 560, height: 320)
        let panel = try await loadedLayout(PendingNBTDraftsPanel(session: session, drafts: drafts), size: size, name: "pending-nbt-drafts", contentReady: true)
        XCTAssertEqual(panel, size)
        let statusSize = CGSize(width: 1040, height: 28)
        let status = try await loadedLayout(
            WorkspaceToolbar(session: session, editing: editing).frame(width: statusSize.width, height: statusSize.height), size: statusSize,
            name: "pending-drafts-status", contentReady: true)
        XCTAssertEqual(status, statusSize)
        await session.shutdown()
    }

    func testInventoryItemCopyFitsTheMinimumIndividualDataPanel() async throws {
        let root: NBT = .compound(["Items": .list(type: 10, [.compound(["Slot": .byte(0), "id": .string("minecraft:diamond_sword"), "count": .int(1)])])])
        let size = CGSize(width: 476, height: 386)
        let grid = InventoryGridPanel(text: .constant(try SNBT.encode(root)), dataVersion: 3955, copyItem: { _ in true })
        let actual = try await loadedLayout(
            ScrollView { grid.padding(12) }.frame(width: size.width, height: size.height), size: size, name: "inventory-item-copy-minimum",
            when: { host in
                self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix("Slot 0: Diamond Sword\n") == true }
            })
        XCTAssertEqual(actual, size)
    }

    func testHistoryCapacityWarningAndClearActionFitTheNarrowPanel() async throws {
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/history-layout")) { _ in nil }
        let editing = EditingSession(document: document) { _ in }
        editing.statusModel.history = DocumentHistory(entries: [.init(index: 1, label: "Fill", changedBlocks: 1)], cursor: 1, worldActions: 4096)
        let size = CGSize(width: Appearance.panelWidth - 16, height: 360)
        let actual = try await loadedLayout(
            HistoryPanel(editing: editing).frame(width: size.width), size: size, name: "history-capacity-warning", contentReady: true)
        XCTAssertEqual(actual.width, size.width)
        XCTAssertLessThanOrEqual(actual.height, size.height)
        await editing.finish()
    }

    func testInventoryCellsAndResourceListsUseCompactVisualEntries() async throws {
        let materials = try TestResources.java1211Materials()
        let root = try InventoryEditing.update(.compound(["id": .string("minecraft:chest")]), slot: 0, item: "minecraft:diamond", count: 64, dataVersion: 3955)
        let grid = try await loadedLayout(
            InventoryGridPanel(text: .constant(try SNBT.encode(root)), dataVersion: 3955, materials: materials).frame(width: 304),
            size: CGSize(width: 304, height: 180), name: "inventory-direct-cells",
            when: { host in self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix("Slot 0: Diamond\n") == true } })
        XCTAssertEqual(grid.width, 304)
        XCTAssertLessThanOrEqual(grid.height, 260)
        _ = try await loadedLayout(
            InventoryStackCount(value: .constant("64"), editing: true, begin: {}, accept: {}, cancel: {}), size: CGSize(width: 30, height: 18),
            name: "inventory-direct-quantity", contentReady: true)
        let guide = try XCTUnwrap(materials.guide)
        _ = try await loadedLayout(
            ResourceGuidePanel(guide: guide, selected: "minecraft:pig", materials: materials), size: CGSize(width: 650, height: 520),
            name: "reference-real-resource-icons")
        _ = try await loadedLayout(
            HStack(spacing: 8) {
                Toggle("Grid", isOn: .constant(true)).fixedSize()
                PixelPicker(title: "Creatures", selection: .constant(CreatureMarkers.auto), values: CreatureMarkers.allCases, label: { $0.title }).frame(
                    width: 200)
            }.toggleStyle(PixelToggleStyle()).background(Appearance.paper), size: CGSize(width: 304, height: 28), name: "map-controls-one-type-style",
            contentReady: true)
    }

    func testPointReadFailureIsVisibleOnTheExpandedMap() async throws {
        try await pointReadFailureLayout(expanded: true)
    }

    func testPointReadFailureIsVisibleOnTheMinimap() async throws {
        try await pointReadFailureLayout(expanded: false)
    }

    private func pointReadFailureScenario() throws -> PlayerSaveScenario {
        let scenario = try PlayerSaveScenario(nested: false)
        do {
            var bytes = try Data(contentsOf: scenario.world.appendingPathComponent("region/r.0.0.mca"))
            let offset = (Int(bytes[0]) << 16 | Int(bytes[1]) << 8 | Int(bytes[2])) * 4096
            bytes[offset + 4] = 3
            bytes[offset + 5] = 127
            try bytes.write(to: scenario.world.appendingPathComponent("region/r.2.0.mca"))
            return scenario
        } catch {
            scenario.remove()
            throw error
        }
    }

    private func pointReadFailureLayout(expanded: Bool) async throws {
        let scenario = AsyncTestCheckpoint(try pointReadFailureScenario())
        defer { scenario.value.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.value.world.appendingPathComponent("logs").path]))
        session.open(scenario.value.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        _ = try XCTUnwrap(session.editing, session.details)
        let camera = AsyncTestCheckpoint(session.camera.position)
        let size = CGSize(width: 1040, height: 480)
        if expanded { session.toggleMap() }
        session.mapClick(.init(x: 1025, y: 3, z: 1), teleport: true, exact: false, projection: .top)
        await session.maps.waitForPicking()
        let message = try XCTUnwrap(session.maps.pointFailure)
        XCTAssertEqual(session.maps.shown, expanded)
        XCTAssertEqual(session.camera.position, camera.value)
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
            name: expanded ? "map-point-visible-failure" : "minimap-point-visible-failure",
            inspect: { host in
                let reason = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == message })
                XCTAssertGreaterThan(reason.visibleRect.height, 10)
                let frame = reason.convert(reason.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, size.width)
                XCTAssertGreaterThanOrEqual(frame.minY, 0)
                XCTAssertLessThanOrEqual(frame.maxY, size.height)
            },
            when: { host in self.reviewHintTargets(host).contains { $0.accessibilityHelp() == message && $0.visibleRect.height > 10 } })
        await session.shutdown()
    }

    func testCursorPreviewFailureKeepsTheTargetAndFitsTheNarrowInspector() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let inspection = session.inspection
        session.startSelecting()
        inspection.update(BlockRay(origin: SIMD3(1.5, 6, 1.5), direction: SIMD3(0, -1, 0)), entities: false)
        await inspection.waitUntilIdle()
        let point = try XCTUnwrap(inspection.block)
        let name = inspection.name
        let failed = WorldDocument(world: URL(fileURLWithPath: "/in-memory/cursor-interface-failure")) { _ in
            throw WorldError.invalid("The preview source is unreadable")
        }
        inspection.preview.update(
            SelectionRequest(selection: BlockSelection(point, point)), revision: 0, document: failed, materials: try XCTUnwrap(editing.exportMaterials))
        await inspection.preview.waitUntilIdle()
        let message = inspection.preview.message
        XCTAssertFalse(message.isEmpty)
        let size = CGSize(width: 320, height: CursorInspectionPanel.height)
        _ = try await loadedLayout(
            CursorInspectionPanel(session: session, inspection: inspection, preview: inspection.preview).frame(width: size.width, height: size.height),
            size: size, name: "cursor-preview-visible-failure",
            inspect: { host in
                let reason = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == message })
                XCTAssertGreaterThan(reason.visibleRect.height, 20)
                let frame = reason.convert(reason.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, size.width)
                XCTAssertGreaterThanOrEqual(frame.minY, 0)
                XCTAssertLessThanOrEqual(frame.maxY, size.height)
            },
            when: { host in self.reviewHintTargets(host).contains { $0.accessibilityHelp() == message && $0.visibleRect.height > 20 } })
        XCTAssertFalse(name.isEmpty)
        XCTAssertEqual(inspection.name, name)
        XCTAssertEqual(inspection.block, point)
        XCTAssertTrue(session.issues.issues.contains { $0.text.contains("The preview source is unreadable") })
        await session.shutdown()
    }

    func testSavedFilesStayAvailableWithoutToolbarButtonsAfterPartialSave() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("logs").path]))
        session.open(scenario.world, preparedMaterials: try TestResources.materials())
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let small = CGSize(width: 1040, height: 480)
        _ = try await loadedLayout(
            WorkspaceView(session: session).frame(width: small.width, height: small.height), size: small, name: "workspace-files-before-save",
            inspect: { host in
                XCTAssertFalse(self.reviewHintTargets(host).contains { $0.accessibilityHelp()?.hasPrefix("Files ") == true })
            })
        await session.players.reload()
        await session.players.choose(scenario.player.id)
        session.players.text = try SNBT.encode(scenario.updated)
        let saved = await session.players.save()
        XCTAssertTrue(saved, session.players.status)
        let receipts = [
            SavedFileChange(file: scenario.world.appendingPathComponent("region/r.0.0.mca")),
            SavedFileChange(file: scenario.file), SavedFileChange(file: scenario.world.appendingPathComponent("region/c.0.0.mcc"), removed: true),
        ]
        editing.statusModel.savedFiles = receipts
        let list = ChangedFilesList(files: SavedFileChange.merging(receipts, with: session.players.savedFiles), root: scenario.world)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(
            list.text,
            "Folder: \(scenario.world.standardizedFileURL.path)\n\nWritten files:\nplayerdata/\(scenario.file.lastPathComponent)\nregion/r.0.0.mca\n\nDeleted files:\nregion/c.0.0.mcc\n"
        )
        for size in [small, CGSize(width: 1440, height: 900)] {
            for failed in [false, true] {
                for filesInitiallyOpen in [false, true] {
                    editing.statusModel.saveNotice = failed ? "Save stopped after publication. Retry Save to finish the remaining files." : nil
                    editing.statusModel.isDirty = failed
                    if filesInitiallyOpen { session.openTools(.files) } else { session.showScene() }
                    _ = try await loadedLayout(
                        WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                        name: "workspace-files-\(Int(size.width))-\(failed)-\(filesInitiallyOpen)",
                        inspect: { host in
                            XCTAssertFalse(
                                self.reviewHintTargets(host).contains {
                                    let hint = $0.accessibilityHelp() ?? ""
                                    return hint.hasPrefix("Files ") && !hint.hasPrefix("Files written or removed ")
                                })
                        })
                    session.openTools(.files)
                    XCTAssertEqual(session.toolWorkspace, .files)
                    _ = try await loadedLayout(
                        WorkspaceView(session: session).frame(width: size.width, height: size.height), size: size,
                        name: "workspace-files-open-\(Int(size.width))-\(failed)-\(filesInitiallyOpen)",
                        inspect: { host in
                            let copy = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp()?.hasPrefix("Copy list\n") == true })
                            XCTAssertGreaterThan(copy.visibleRect.height, 10)
                        })
                    session.escapeWorkspace()
                    XCTAssertEqual(editing.statusModel.savedFiles, receipts)
                    XCTAssertEqual(editing.saveNotice != nil, failed)
                }
            }
        }
        await session.shutdown()
    }

    func testCompactUtilitiesGrowWithContentAndLeaveTheSceneVisible() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.openTools(.files)
        let empty = try await loadedLayout(
            ToolWorkspace(session: session, editing: editing, section: .files, maximumHeight: 340), size: CGSize(width: 320, height: 420),
            name: "files-compact-empty")
        XCTAssertEqual(empty.width, 320)
        XCTAssertLessThan(empty.height, 256, "All fragment fields remain visible with framed actions")
        _ = try await loadedLayout(
            WorkspaceOverlays(session: session, editing: editing), size: CGSize(width: 1040, height: 480), name: "files-compact-over-scene")
        editing.statusModel.savedFiles = (0..<80).map { SavedFileChange(file: fixture.root.appendingPathComponent("region/r.\($0).0.mca")) }
        let populated = try await loadedLayout(
            ToolWorkspace(session: session, editing: editing, section: .files, maximumHeight: 340), size: CGSize(width: 320, height: 420),
            name: "files-compact-many")
        XCTAssertGreaterThan(populated.height, empty.height + 80)
        XCTAssertLessThanOrEqual(populated.height, 393)
        session.escapeWorkspace()
        XCTAssertTrue(session.showsScene)
        XCTAssertTrue(session.editing === editing)
        let documentHistory = await editing.document.history()
        XCTAssertTrue(documentHistory.entries.isEmpty)
        await session.shutdown()
    }

    func testSharedNumericCellsKeepDigitsOnOneCenteredLine() async throws {
        let values = ["0", "-30000000", "2047", "-123.75", "2.031", "3.5", "2.5"]
        for (name, font, formatted) in [("body", Appearance.body, false), ("note", Appearance.note, false), ("formatted", Appearance.body, true)] {
            let view = HStack(spacing: 4) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    Group {
                        if formatted {
                            TextField("", value: .constant(Double(value)!), format: .number.grouping(.never).precision(.fractionLength(0...3)))
                        } else {
                            TextField("", text: .constant(value))
                        }
                    }.foregroundStyle(Appearance.ink).modifier(PixelTextFieldAppearance(axis: index < 3 ? index : nil)).frame(width: 104)
                }
            }.font(font).preferredColorScheme(.light)
            let size = CGSize(width: 752, height: Appearance.controlHeight)
            _ = try await loadedLayout(
                view, size: size, name: "numeric-cells-" + name,
                inspect: { host in
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let scale = CGFloat(bitmap.pixelsHigh) / size.height
                    for index in values.indices {
                        var rows: [Int] = []
                        let start = Int(CGFloat(index * 108 + 12) * scale)
                        let end = Int(CGFloat(index * 108 + 102) * scale)
                        for y in 0..<bitmap.pixelsHigh {
                            for x in start..<end {
                                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                                if max(color.redComponent, color.greenComponent, color.blueComponent) < 0.3, color.alphaComponent > 0.9 {
                                    rows.append(y)
                                    break
                                }
                            }
                        }
                        let first = try XCTUnwrap(rows.min(), values[index])
                        let last = try XCTUnwrap(rows.max(), values[index])
                        let center = CGFloat(first + last + 1) / (2 * scale)
                        print("Numeric optical center: \(name) \(values[index]) = \(center)")
                        XCTAssertEqual(center, size.height / 2, accuracy: 0.75, name + " · " + values[index])
                        XCTAssertLessThan(CGFloat(last - first + 1) / scale, 20, name + " · " + values[index])
                    }
                }, contentReady: true)
        }
    }

    func testChangedFilesAndTransferActionsFitTheNarrowPanel() async throws {
        let root = URL(fileURLWithPath: "/server copy/Very long world name with spaces")
        let files = [
            SavedFileChange(file: root.appendingPathComponent("dimensions/minecraft/the_nether/region/r.-123456.123456.mca")),
            SavedFileChange(file: root.appendingPathComponent("playerdata/12345678-1234-1234-1234-123456789abc.dat")),
            SavedFileChange(file: root.appendingPathComponent("region/c.-123456.123456.mcc"), removed: true),
        ]
        let size = CGSize(width: Appearance.panelWidth - 16, height: 440)
        let actual = try await loadedLayout(
            ChangedFilesPanel(list: ChangedFilesList(files: files, root: root)).frame(width: size.width),
            size: size, name: "changed-files-transfer", contentReady: true)
        XCTAssertEqual(actual.width, size.width)
        XCTAssertLessThanOrEqual(actual.height, size.height)
    }

    func testNumberedInventorySlotKeepsInvalidInputInTheCompactPanel() async throws {
        let root: NBT = .compound([
            "id": .string("minecraft:hopper"),
            "Items": .list(type: 10, [.compound(["Slot": .byte(-128), "id": .string("minecraft:diamond"), "Count": .byte(4)])]),
        ])
        let text = try SNBT.encode(root)
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3700)
        editor.choose(-128, entries: [-128: root["Items"]!.items[0]])
        editor.countText = "bad"
        editor.acceptInput(
            source: text, key: "Items", path: [], dataVersion: 3700, acceptance: "Apply to accept.", current: { text },
            accept: { _ in XCTFail("Invalid input must not reach the draft") })
        let size = CGSize(width: Appearance.panelWidth - 16, height: 386)
        let grid = InventoryGridPanel(text: .constant(text), dataVersion: 3700, input: input)
        let actual = try await loadedLayout(
            ScrollView { grid.padding(8) }.frame(width: size.width, height: size.height), size: size, name: "inventory-numbered-slot-invalid-count",
            inspect: { host in
                let reason = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == editor.message })
                XCTAssertGreaterThan(reason.visibleRect.height, 10)
            },
            when: { host in
                self.textFieldValues(host).contains("bad")
                    && self.reviewHintTargets(host).contains {
                        let help = $0.accessibilityHelp() ?? ""
                        return help.hasPrefix("Quantity · ") && !help.contains("Unavailable:")
                    }
            })
        XCTAssertEqual(actual, size)
        XCTAssertEqual(editor.selected, -128)
        XCTAssertEqual(editor.countText, "bad")
        XCTAssertTrue(editor.hasInputChanges)
        XCTAssertTrue(editor.message.contains("Quantity"))

    }

    func testModernInventoryQuantityRefusalIsVisibleAndCorrectionKeepsTheOwner() async throws {
        let stack: NBT = .compound(["Slot": .byte(26), "id": .string("minecraft:diamond"), "count": .int(4), "mod:keep": .long(99)])
        let original = try SNBT.encode(.compound(["id": .string("minecraft:chest"), "Items": .list(type: 10, [stack])]))
        let input = InventoryInputSession()
        let editor = input.editor(key: "Items", path: [], dataVersion: 3955)
        editor.choose(26, entries: [26: stack])
        var text = original
        var hosts: [NSView] = []
        defer { withExtendedLifetime(hosts) {} }
        let size = CGSize(width: 304, height: 320)
        for (index, value) in ["100", "bad", "−1"].enumerated() {
            editor.countText = value
            editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
            _ = try await loadedLayout(
                InventoryGridPanel(text: .constant(text), dataVersion: 3955, input: input), size: size,
                name: "inventory-quantity-refusal-\(index)", nativeRouting: false,
                inspect: { host in
                    hosts.append(host)
                    let reason = try XCTUnwrap(self.reviewHintTargets(host).first { $0.accessibilityHelp() == editor.message })
                    XCTAssertGreaterThan(reason.visibleRect.height, 10)
                    let rect = reason.convert(reason.bounds, to: host)
                    XCTAssertGreaterThanOrEqual(rect.minX, 0)
                    XCTAssertLessThanOrEqual(rect.maxX, size.width + 0.5)
                    XCTAssertLessThanOrEqual(rect.maxY, size.height + 0.5)
                },
                when: { host in
                    self.textFieldValues(host).contains(value)
                        && self.reviewHintTargets(host).contains {
                            let help = $0.accessibilityHelp() ?? ""
                            return help.hasPrefix("Quantity · ") && !help.contains("Unavailable:")
                        }
                })
            XCTAssertEqual(editor.selected, 26)
            XCTAssertEqual(editor.countText, value)
            XCTAssertTrue(editor.message.contains("0…99"))
            XCTAssertEqual(text, original)
        }
        editor.countText = "5"
        editor.acceptInput(source: text, key: "Items", path: [], dataVersion: 3955, acceptance: "", current: { text }, accept: { text = $0 })
        await editor.waitUntilIdle()
        XCTAssertFalse(editor.hasInputChanges)
        let saved = try XCTUnwrap(SNBT.decode(text)["Items"]?.items.first)
        XCTAssertEqual(saved["count"], .int(5))
        XCTAssertEqual(saved["mod:keep"], .long(99))
        XCTAssertEqual(editor.selected, 26)
    }

    func testIndividualWorldAndStructureDestinationsFitTheMinimumWindow() async throws {
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        let session = DocumentSession(options: try LaunchOptions(["--no-cache", "--logs", scenario.world.appendingPathComponent("drafts").path]))
        let materials = MaterialLibrary(textures: [TexturePixels(name: "stone", rgba: [UInt8](repeating: 255, count: 1024))], layers: ["stone": 0])
        session.open(scenario.world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing, session.details)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let size = CGSize(width: 1040, height: 480)
        let worldSize = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
            name: "individual-world-destinations-minimum")
        XCTAssertEqual(worldSize, size)
        session.workshop.createEmpty()
        await session.workshop.waitUntilReady()
        let child = try XCTUnwrap(session.workshop.editor)
        let structure = try XCTUnwrap(child.editing, child.details)
        child.openTemplateFields()
        await individual.waitUntilIdle()
        let structureSize = try await loadedLayout(
            TemplateFieldsPanel(session: child, editing: structure, individual: individual).frame(width: size.width, height: size.height), size: size,
            name: "individual-structure-destinations-minimum")
        XCTAssertEqual(structureSize, size)
        await session.shutdown()
    }

    func testIndividualPendingEditsAndNamedPlayerEquipmentFitTheMinimumWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        draft.value = try draft.value.settingCount(64)
        let size = CGSize(width: 1040, height: 480)
        let pendingSize = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
            name: "individual-pending-minimum")
        XCTAssertEqual(pendingSize, size)
        XCTAssertFalse(draft.previewIsCurrent)
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        session.players.world = scenario.world
        await session.players.loadIfNeeded()
        await session.players.choose(scenario.player.id)
        let helmet = try InventoryEditing.update(
            try SNBT.decode(session.players.text), slot: 103, item: "minecraft:leather_helmet", count: 1, dataVersion: 3955, key: "Inventory")
        session.players.text = try SNBT.encode(
            InventoryEditing.update(helmet, slot: -106, item: "minecraft:diamond", count: 2, dataVersion: 3955, key: "Inventory"))
        individual.discardTemplate(in: session)
        session.templateFieldsShown = false
        session.openPlayerDataEditor(tab: .inventory)
        let context = try XCTUnwrap(session.activeDataContext)
        let panelSize = CGSize(width: 476, height: 386)
        let equipmentSize = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(
                width: panelSize.width, height: panelSize.height), size: panelSize, name: "individual-player-equipment-minimum")
        XCTAssertEqual(equipmentSize, panelSize)
        let expandedSize = CGSize(width: 476, height: 600)
        let expandedEquipment = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(
                width: expandedSize.width, height: expandedSize.height), size: expandedSize, name: "individual-player-equipment-expanded")
        XCTAssertEqual(expandedEquipment, expandedSize)
        guard case .compound(var modern) = try SNBT.decode(session.players.text) else { return XCTFail("Player compound") }
        modern["Inventory"] = .list(type: 10, (modern["Inventory"]?.items ?? []).filter { PlayerEquipmentSlot(rawValue: $0["Slot"]?.integer ?? 0) == nil })
        modern["equipment"] = .compound([
            "head": .compound(["id": .string("minecraft:diamond_helmet")]), "offhand": .compound(["id": .string("minecraft:shield")]),
        ])
        session.players.text = try SNBT.encode(.compound(modern))
        let modernSize = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(
                width: panelSize.width, height: panelSize.height), size: panelSize, name: "individual-player-modern-equipment-minimum")
        XCTAssertEqual(modernSize, panelSize)
        await session.shutdown()
    }

    func testIndividualCatalogTemplateAndLiveInventoryFitTheMinimumWindow() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let individual = session.individual
        session.openTemplateFields()
        individual.choose("minecraft:diamond", kind: .item, in: session)
        await individual.waitUntilIdle()
        let size = CGSize(width: 1040, height: 480)
        let itemSize = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
            name: "individual-item-minimum")
        XCTAssertEqual(itemSize, size)
        for tab in [DataEditorTab.fields, .nbt] {
            individual.editorShown = true
            individual.editorTab = tab
            let editorSize = try await loadedLayout(
                TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
                name: "individual-editor-\(tab)-minimum")
            XCTAssertEqual(editorSize, size)
        }
        individual.editorShown = false
        let closedSize = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: size.width, height: size.height), size: size,
            name: "individual-editor-closed-minimum")
        XCTAssertEqual(closedSize, size)
        let narrow = CGSize(width: Appearance.panelWidth, height: size.height)
        _ = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: narrow.width, height: narrow.height), size: narrow,
            name: "individual-editor-closed-sidebar")
        individual.editorShown = true
        _ = try await loadedLayout(
            TemplateFieldsPanel(session: session, editing: editing, individual: individual).frame(width: narrow.width, height: narrow.height), size: narrow,
            name: "individual-editor-fields-sidebar")
        individual.editorShown = false
        session.templateFieldsShown = false
        editing.choose(BlockPosition(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        let context = try XCTUnwrap(session.activeDataContext)
        let chestSize = try await loadedLayout(
            DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(width: size.width, height: size.height),
            size: size, name: "select-chest-minimum")
        XCTAssertEqual(chestSize, size)
        editing.projections.mode = .model
        let selectionSize = try await loadedLayout(
            WorkspaceInspector(session: session, editing: editing, height: size.height, showsDocumentContext: false).frame(
                width: size.width, height: size.height), size: size, name: "selection-without-rotation-minimum")
        XCTAssertEqual(selectionSize, size)
        let rotationSize = try await loadedLayout(
            BlockRotationPanel(editing: editing).frame(width: Appearance.panelWidth - 16), size: CGSize(width: Appearance.panelWidth - 16, height: 190),
            name: "rotation-axis-buttons-minimum")
        XCTAssertEqual(rotationSize.width, Appearance.panelWidth - 16)
        let inventorySize = CGSize(width: 476, height: 386)
        let inventory = DataWorkspace(
            session: session, editing: editing, players: session.players, context: DataEditorContext(target: .block, title: "Chest", tab: .inventory))
        let inventoryResult = try await loadedLayout(
            inventory.frame(width: inventorySize.width, height: inventorySize.height), size: inventorySize, name: "individual-inventory-minimum")
        XCTAssertEqual(inventoryResult, inventorySize)
        await session.shutdown()
    }

    func testWorldMapRendersAfterOpeningAboveTheTerrain() async throws {
        let path = ProcessInfo.processInfo.environment["STRUCTURA_MAP_LATENCY_WORLD"]
        let world = try path.map { URL(fileURLWithPath: $0) } ?? makeTestWorld()
        defer { if path == nil { try? FileManager.default.removeItem(at: world) } }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let materials = try path == nil ? MaterialLibrary(textures: [], layers: [:]) : TestResources.materials()
        let session = DocumentSession(options: try LaunchOptions([]))
        session.maps.mode = .slice
        await session.maps.connect(store: store, materials: materials, height: .overworld, document: document, bounds: nil)
        _ = try await store.read(ColumnAddress(x: 0, z: 0))
        let position = InterfaceCameraPosition(path == nil ? SIMD3<Double>(8, 124, 8) : SIMD3<Double>(-188, 124, 190))
        session.camera.position = position.value
        session.maps.update(position: position.value, sideVisible: true)
        await session.maps.waitUntilIdle()
        for width in [240.0, 320, 480] {
            let size = CGSize(width: width, height: width * 2)
            _ = try await loadedLayout(
                VStack(spacing: 0) {
                    MapPanel(session: session, height: width, width: width)
                    ForEach(session.maps.crossSections, id: \.projection) { plane in
                        MapCrossSection(session: session, plane: plane, imageHeight: width / 2, width: width)
                    }
                }.frame(width: width).hoverHints(), size: size, name: "three-maps-loaded-\(Int(width))",
                inspect: { host in
                    let modes = self.reviewHintTargets(host).filter {
                        $0.accessibilityHelp()?.hasPrefix("Slice · S\n") == true || $0.accessibilityHelp()?.hasPrefix("Projection · P\n") == true
                    }
                    XCTAssertEqual(modes.count, 2)
                    for mode in modes {
                        XCTAssertEqual(mode.bounds.size, CGSize(width: 28, height: 28))
                        XCTAssertTrue(host.bounds.contains(mode.convert(mode.bounds, to: host)))
                    }
                })
        }
        let editing = EditingSession(document: document) { _ in }
        XCTAssertEqual(
            try layout(EntityCreationPanel(editing: editing, session: session, expanded: true).frame(width: Appearance.panelWidth - 16), name: "add-entity")
                .width, Appearance.panelWidth - 16)
        XCTAssertEqual(
            try layout(
                EntityCreationPanel(
                    editing: editing, session: session, creation: EntityCreation(kind: .item, identifier: "minecraft:diamond", count: 7), expanded: true
                ).frame(width: Appearance.panelWidth - 16), name: "add-dropped-item"
            ).width, Appearance.panelWidth - 16)
        _ = try layout(WorkspaceOverlays(session: session, editing: editing).frame(width: 1200, height: 704), name: "map-sidebar-loaded")
        let started = Date()
        session.maps.shown = true
        session.maps.update(position: position.value, sideVisible: false, force: true)
        await session.maps.waitUntilIdle()
        XCTAssertEqual(session.maps.mode, .surface)
        XCTAssertFalse(session.maps.isUpdating(.top))
        XCTAssertNotNil(session.maps.contents[.top]?.image)
        XCTAssertTrue(session.maps.contents[.top]?.frame.pixels.contains(where: { $0 != 0 }) == true)
        print("MAP_OPEN visible surface ready: \(Date().timeIntervalSince(started)*1000) ms")
        _ = try layout(MapWorkspace(session: session).frame(width: 1200, height: 680), name: "world-map-loaded")
        session.maps.colorStyle = MapColorStyle(coloring: .height, contours: true)
        session.maps.chunkGrid = true
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session).frame(width: 680, height: 452), name: "world-map-height")
        session.maps.chooseMode(.cutaway)
        session.maps.setPlane(path == nil ? 4 : 80)
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session).frame(width: 1200, height: 680), name: "world-map-cutaway")
        session.maps.entityFilter = MapEntityFilter(identifiers: ["minecraft:zombie"])
        await session.maps.waitUntilIdle()
        XCTAssertEqual(
            try layout(MapWorkspace(session: session, usesMetal: false).frame(width: 680, height: 452), name: "world-map-find-ores"),
            CGSize(width: 680, height: 452))
        session.maps.selectProjection(.east)
        await session.maps.waitUntilIdle()
        _ = try layout(MapWorkspace(session: session, usesMetal: false).frame(width: 1040, height: 640), name: "world-map-find-east")
        await session.maps.retire().value
    }

    func testPlayerProfileHeaderKeepsItsIconAfterStoneChestAndClearInEveryTab() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        let profile = try PlayerSaveScenario(nested: false)
        defer { profile.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.players.world = profile.world
        let loaded = await session.players.reload()
        XCTAssertTrue(loaded)
        await session.players.choose(profile.player.id)
        var original: Data?
        for (name, point) in [("clear", nil), ("stone", BlockPosition.zero), ("chest", BlockPosition(x: 5, y: 1, z: 5))] {
            if let point {
                editing.choose(point, extending: false)
                await editing.selectionModel.information.wait()
            } else {
                editing.clear()
            }
            for tab in DataEditorTab.allCases {
                let context = DataEditorContext(target: .player, title: profile.player.name, playerID: profile.player.id, tab: tab)
                let size = CGSize(width: 320, height: 520)
                _ = try await loadedLayout(
                    DataWorkspace(session: session, editing: editing, players: session.players, context: context).frame(width: size.width, height: size.height),
                    size: size, name: "profile-icon-" + name + "-" + tab.rawValue,
                    inspect: { host in
                        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                        host.cacheDisplay(in: host.bounds, to: bitmap)
                        let scale = CGFloat(bitmap.pixelsWide) / size.width
                        let crop = CGRect(x: 8 * scale, y: 8 * scale, width: 28 * scale, height: 28 * scale)
                        let icon = try XCTUnwrap(bitmap.cgImage?.cropping(to: crop))
                        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: icon).representation(using: .png, properties: [:]))
                        if let original { XCTAssertEqual(png, original, name + " / " + tab.rawValue) } else { original = png }
                    })
                XCTAssertEqual(context.identity(in: session).title, profile.player.name)
            }
        }
        XCTAssertEqual(try Data(contentsOf: profile.file), profile.original)
        await session.shutdown()
    }

    func testPlayerInspectorKeepsInventoryOnSelectAndFieldsFitTheFullEditor() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let data: NBT = .compound([
            "id": .string("minecraft:player"), "Name": .string("Kiri"), "Pos": .list(type: 6, [.double(4.5), .double(1), .double(4.5)]),
            "Rotation": .list(type: 5, [.float(37), .float(21)]), "Health": .float(20), "SelectedItemSlot": .int(3), "Inventory": .list(type: 10, []),
        ])
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [data])).first)
        let player = PlayerData(
            id: "local", name: "Kiri", file: fixture.file, world: fixture.root, nested: true, root: data, player: data, digest: Data(), dataVersion: 3955)
        session.scenePlayer.show(player, entity: entity)
        session.scenePlayer.selectDisplayed(editing: editing)
        await editing.projections.waitUntilIdle()
        for tool in [PointerTool.select, .paint, .erase] {
            editing.brushModel.pointerTool = tool
            let size = try layout(WorkspaceInspector(session: session, editing: editing, height: 650), name: "player-inspector-" + tool.rawValue.lowercased())
            XCTAssertEqual(size.width, Appearance.panelWidth)
            XCTAssertEqual(session.scenePlayer.selected?.id, "local")
        }
        editing.brushModel.pointerTool = .select
        let dock = try layout(ActionBar(session: session), name: "player-actions")
        XCTAssertEqual(dock, CGSize(width: ActionBar.width, height: Appearance.controlHeight + Appearance.grid * 2))
        _ = try layout(
            NBTTreePanel(
                text: .constant(try SNBT.encode(data)), expanded: true, fillsSpace: true, focusPath: [.key("SelectedItemSlot")], player: true,
                worker: editing.files
            ).frame(width: 680, height: 452), name: "player-fields")
        await session.shutdown()
    }

    private func layout<V: View>(_ view: V, name: String) throws -> NSSize {
        let host = NSHostingView(
            rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(
                PixelToggleStyle()
            )
        )
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        try saveLayoutSnapshot(host, name: name)
        return size
    }

    func testDataWorkspaceKeepsOwnerCoordinatesAndDraftFeedbackVisible() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10, [fixture.value.entities![0]])).first)
        editing.select(entity)
        editing.inspectEntities(reload: false)
        await editing.settleCurrentAction()
        session.openDataEditor(entities: true, focusPath: [.key("Entities"), .index(0), .key("Pos"), .index(0)])
        let fieldSize = try await loadedLayout(
            WorkspaceView(session: session).frame(width: 1040, height: 480),
            size: CGSize(width: 1040, height: 480), name: "entity-data-fields-document-position",
            afterLayout: { host in
                let root = try SNBT.decode(editing.objectModel.entitiesNBT)
                let path = NBTPath(components: [.key("Entities"), .index(0), .key("Pos"), .index(0)])
                editing.objectModel.entitiesNBT = try SNBT.encode(path.replacing(in: root, with: .double(20.25)))
                editing.proposeEntities()
                await editing.settleCurrentAction()
                XCTAssertNotNil(editing.preview, editing.statusModel.fileMessage)
                editing.apply()
                await editing.waitForAction()
                await waitForLayout(host, when: { !editing.objectModel.entitiesNBT.isEmpty })
                await editing.settleCurrentAction()
                XCTAssertFalse(editing.objectModel.entitiesNBT.isEmpty, "Fields must refresh after Apply moves their owner")
                XCTAssertFalse(editing.objectModel.drafts.isDirty)
                XCTAssertEqual(editing.selectedEntity?.position.x, 20.25)
            }, contentReady: true)
        XCTAssertEqual(fieldSize, CGSize(width: 1040, height: 480))
        let item: NBT = .compound(["id": .string("minecraft:diamond"), "count": .int(7), "Slot": .byte(0)])
        let root = try SNBT.decode(editing.objectModel.entitiesNBT)
        var nodes = root["Entities"]!.items
        guard case .compound(var owner) = nodes[0] else { return XCTFail("Inventory owner") }
        owner["Inventory"] = .list(type: 10, [item])
        nodes[0] = .compound(owner)
        editing.objectModel.entitiesNBT = try SNBT.encode(.compound(["Entities": .list(type: 10, nodes)]))
        session.openDataEditor(entities: true, tab: .inventory)
        let inventorySize = try await loadedLayout(
            WorkspaceView(session: session).frame(width: 1040, height: 480), size: CGSize(width: 1040, height: 480), name: "entity-data-inventory-owner",
            when: { host in
                self.reviewHintTargets(host).contains {
                    let help = $0.accessibilityHelp() ?? ""
                    return help.hasPrefix("Quantity · 0…") && !help.contains("Unavailable:")
                }
            })
        XCTAssertEqual(inventorySize, CGSize(width: 1040, height: 480))
        let scenario = try PlayerSaveScenario(nested: false)
        defer { scenario.remove() }
        session.players.world = scenario.world
        await session.players.reload()
        session.players.text = try SNBT.encode(scenario.updated)
        let playerSize = try await loadedLayout(
            PlayersPanel(session: session, players: session.players), size: CGSize(width: 600, height: 540), name: "players-drafts-reload")
        XCTAssertEqual(playerSize.width, 600)
        await session.shutdown()
    }

    private func saveLayoutSnapshot(_ host: NSView, name: String) throws {
        if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
            for scale in [1.0, 2.0] {
                let bitmap = try XCTUnwrap(
                    NSBitmapImageRep(
                        bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * scale), pixelsHigh: Int(host.bounds.height * scale), bitsPerSample: 8,
                        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                bitmap.size = host.bounds.size
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
                    to: URL(fileURLWithPath: directory).appendingPathComponent(name + "-\(Int(scale))x.png"))
            }
        }
    }

    private func loadedLayout<V: View>(
        _ view: V, size: CGSize, name: String, nativeRouting: Bool = true, inspect: @MainActor (NSView) throws -> Void = { _ in },
        afterLayout: (@MainActor (NSView) async throws -> Void)? = nil, contentReady: Bool = false,
        when contentIsReady: (@MainActor (NSView) -> Bool)? = nil
    ) async throws -> CGSize {
        let host = NSHostingView(
            rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(
                PixelToggleStyle()
            )
        )
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        let window = nativeRouting ? NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: true) : nil
        window?.isReleasedWhenClosed = false
        window?.contentView = host
        defer {
            window?.contentView = nil
            window?.close()
        }
        if contentReady || contentIsReady != nil {
            await waitForLayout(host, when: { contentIsReady?(host) ?? true })
        } else {
            try await Task.sleep(for: .milliseconds(400))
        }
        window?.setContentSize(size)
        if let afterLayout {
            try await afterLayout(host)
            await waitForLayout(host)
        } else if contentReady || contentIsReady != nil {
            await waitForLayout(host)
        } else {
            try await Task.sleep(for: .milliseconds(100))
            host.layoutSubtreeIfNeeded()
        }
        try inspect(host)
        try saveLayoutSnapshot(host, name: name)
        return host.fittingSize
    }

    func testReferenceFactsKeepShortValuesOnOneRowAndWrapLongDescriptions() throws {
        func card(_ facts: [ResourceKnowledge.Fact], width: CGFloat) -> some View {
            let entry = ResourceGuide.Entry(
                id: "example:reference", name: "Reference", kinds: ["item"], description: "", tags: [], properties: [:], facts: facts)
            return ResourceGuideCard(entry: entry, showsSummary: false, showsLinks: false, showsBlockStates: false).frame(width: width).background(
                Appearance.paper)
        }
        let short: [ResourceKnowledge.Fact] = [
            .init(title: "Food restored", text: "8 hunger points"),
            .init(title: "Saturation restored", text: "12.8 points"), .init(title: "Stack size", text: "64"),
        ]
        for width in [CGFloat(240), 304] {
            let size = try layout(card(short, width: width), name: "reference-facts-short-\(Int(width))")
            XCTAssertEqual(size.width, width)
            XCTAssertLessThanOrEqual(size.height, 60, "Short facts should leave room for the recipe")
        }
        let long: [ResourceKnowledge.Fact] = [
            .init(
                title: "How this individual remains in the world after leaving this area",
                text: "Marked to remain in the world instead of naturally despawning. The saved state belongs to this individual."),
            .init(title: "Source", text: "First line\nSecond line\nLast line"),
        ]
        let wide = try layout(card(long, width: 304), name: "reference-facts-long-304")
        let narrow = try layout(card(long, width: 240), name: "reference-facts-long-240")
        XCTAssertGreaterThan(wide.height, 100, "Long descriptions must retain their lines")
        XCTAssertGreaterThanOrEqual(narrow.height, wide.height, "A narrower panel must grow instead of clipping text")
    }

    func testReferenceAndInventoryHaveReadableLayoutsWithoutReplacingNBT() async throws {
        let materials = try TestResources.materials()
        let guide = try XCTUnwrap(materials.guide)
        let reference = try layout(ResourceGuidePanel(guide: guide, selected: "minecraft:sculk_sensor"), name: "reference-sculk")
        XCTAssertEqual(reference, CGSize(width: 650, height: 520))
        let nbt =
            #"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:64},{Slot:8b,id:"minecraft:diamond_sword",count:1,components:{"minecraft:damage":3}}]}"#
        let grid = try layout(
            InventoryGridPanel(text: .constant(nbt), dataVersion: 3955, materials: materials).frame(width: Appearance.panelWidth - 16), name: "inventory-chest")
        XCTAssertEqual(grid.width, Appearance.panelWidth - 16)
        XCTAssertLessThanOrEqual(grid.height, 260)
        let entry = try XCTUnwrap(guide.entry("minecraft:sculk_sensor"))
        let card = try layout(ResourceGuideCard(entry: entry).frame(width: Appearance.panelWidth - 16), name: "reference-card")
        XCTAssertEqual(card.width, Appearance.panelWidth - 16)
        XCTAssertGreaterThan(card.height, 40)
        let values = NBTFocusValues()
        let host = NSHostingView(rootView: NBTFocusView(values: values, text: values.text))
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 420)
        await waitForLayout(host, when: { self.textFieldValues(host).contains("7") })
        XCTAssertTrue(textFieldValues(host).contains("7"))
        values.text = #"{Items:[{id:"minecraft:diamond",Count:64b}]}"#
        host.rootView = NBTFocusView(values: values, text: values.text)
        await waitForLayout(host, when: { self.textFieldValues(host).contains("64") && !self.textFieldValues(host).contains("7") })
        XCTAssertEqual(values.input.field?.draft, "64")
        XCTAssertTrue(textFieldValues(host).contains("64"), textFieldValues(host).description)
        XCTAssertFalse(textFieldValues(host).contains("7"), textFieldValues(host).description)
    }

    func testInventoryFieldsFollowANewInputOwnerWithTheSameStoredText() async throws {
        let text = #"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:7}]}"#
        let first = InventoryInputSession()
        let host = NSHostingView(rootView: InventoryGridPanel(text: .constant(text), dataVersion: 3955, input: first))
        host.frame = NSRect(x: 0, y: 0, width: 304, height: 500)
        let firstEditor = first.editor(key: "Items", path: [], dataVersion: 3955)
        await waitForLayout(host, when: { !firstEditor.item.isEmpty && self.textFieldValues(host).contains("7") })
        XCTAssertEqual(firstEditor.item, "minecraft:diamond")
        XCTAssertEqual(firstEditor.count, 7)
        let second = InventoryInputSession()
        let secondEditor = second.editor(key: "Items", path: [], dataVersion: 3955)
        host.rootView = InventoryGridPanel(text: .constant(text), dataVersion: 3955, input: second)
        await waitForLayout(host, when: { !secondEditor.item.isEmpty && self.textFieldValues(host).contains("7") })
        XCTAssertEqual(secondEditor.item, "minecraft:diamond")
        XCTAssertEqual(secondEditor.count, 7)
        secondEditor.countText = "seven"
        host.rootView = InventoryGridPanel(text: .constant(text), dataVersion: 3955, input: second)
        await waitForLayout(host, when: { self.textFieldValues(host).contains("seven") })
        XCTAssertEqual(secondEditor.countText, "seven")
        XCTAssertTrue(secondEditor.hasInputChanges)
    }

    func testEditingPanelsFitTheSidePanel() async throws {
        let world = try makeTestWorld()
        defer { try? FileManager.default.removeItem(at: world) }
        let store = WorldStore(world: world)
        let document = WorldDocument(world: world) { try await store.documentSource($0) }
        let editing = EditingSession(document: document) { _ in }
        let chosenView = editing.projections.mode
        defer { editing.projections.mode = chosenView }
        editing.projections.mode = .sides
        let glass = BlockState(name: "minecraft:glass", properties: [:])
        for x in 1...3 {
            _ = try await document.fill(BlockSelection(BlockPosition(x: x, y: 1, z: 1), BlockPosition(x: x, y: 2, z: 1)), with: glass, id: UUID())
        }
        _ = try await document.undo(id: UUID())
        await editing.refreshStatus()
        editing.setCorner(BlockPosition(x: 1, y: 1, z: 1), second: false)
        editing.setCorner(BlockPosition(x: 12, y: 6, z: 9), second: true)
        editing.search.text = "glass"
        editing.search.find(selection: editing.selection, cells: nil, center: SIMD3(8, 8, 8))
        await editing.search.waitUntilIdle()
        XCTAssertEqual(editing.search.result?.total, 4)
        editing.search.chosen = editing.search.rows.first
        let session = DocumentSession(options: try LaunchOptions([]))
        editing.brushModel.pointerTool = .terrain
        editing.brushModel.terrainOperation = .raise
        XCTAssertEqual(
            try layout(TerrainBrushPanel(editing: editing).frame(width: Appearance.panelWidth - 16), name: "terrain-brush").width,
            Appearance.panelWidth - 16)
        editing.brushModel.terrainOperation = .level
        XCTAssertEqual(
            try layout(TerrainBrushPanel(editing: editing).frame(width: Appearance.panelWidth - 16), name: "terrain-level").width,
            Appearance.panelWidth - 16)
        editing.brushModel.terrainOperation = .smooth
        editing.brushModel.moveWithTerrain = true
        XCTAssertEqual(
            try layout(TerrainBrushPanel(editing: editing).frame(width: Appearance.panelWidth - 16), name: "terrain-smooth").width,
            Appearance.panelWidth - 16)
        editing.brushModel.pointerTool = .select
        XCTAssertEqual(try layout(WorkspaceView(session: session).frame(width: 680, height: 452), name: "whole-window-680"), CGSize(width: 680, height: 452))
        for section in [ToolSection.blocks, .objects, .history, .files] {
            let tab = section.rawValue
            let size = try layout(
                EditingPanel(editing: editing, session: session, section: section).frame(width: Appearance.panelWidth), name: "tools-" + tab.lowercased())
            XCTAssertEqual(size.width, Appearance.panelWidth, tab)
        }

        for section in ToolSection.allCases {
            XCTAssertEqual(
                try layout(
                    ToolWorkspace(session: session, editing: editing, section: section).frame(width: 1040, height: 640),
                    name: "tools-workspace-" + section.rawValue.lowercased()), CGSize(width: 1040, height: 640))
        }

        XCTAssertEqual(
            try layout(WorkspaceToolbar(session: session, editing: editing).frame(width: 680), name: "toolbar-controls-680"), CGSize(width: 680, height: 28))
        for size in [CGSize(width: 1040, height: 340), CGSize(width: 1512, height: 850)] {
            let suffix = String(Int(size.width))
            let empty = try layout(
                WorkspaceOverlays(session: session, editing: editing).frame(width: size.width, height: size.height), name: "workspace-" + suffix)
            XCTAssertEqual(empty, size)
            XCTAssertEqual(
                try layout(
                    WorkspaceOverlays(session: session, editing: editing).frame(width: size.width, height: size.height), name: "workspace-tools-" + suffix),
                size)
            session.maps.shown = true
            XCTAssertEqual(try layout(MapWorkspace(session: session).frame(width: size.width, height: size.height), name: "map-grid-" + suffix), size)
            session.maps.focus(.north)
            XCTAssertEqual(try layout(MapWorkspace(session: session).frame(width: size.width, height: size.height), name: "map-focused-" + suffix), size)
            session.maps.focus(nil)
            session.maps.shown = false
        }
        for width in [680.0, 1200.0] {
            XCTAssertEqual(try layout(LoadingStatusBar(session: session).frame(width: width), name: "loading-\(Int(width))"), CGSize(width: width, height: 28))
            XCTAssertGreaterThan(try layout(ExitSheet(session: session).frame(width: width), name: "exit-\(Int(width))").height, 100)
        }

        for (name, size) in [
            ("editing-panel", try layout(EditingPanel(editing: editing, session: session).frame(width: Appearance.panelWidth), name: "editing-panel")),
            ("history", try layout(HistoryPanel(editing: editing).frame(width: Appearance.panelWidth - 16), name: "history")),
            (
                "find",
                try layout(
                    ObjectSearchPanel(search: editing.search, editing: editing, session: session, expanded: true).frame(width: Appearance.panelWidth - 16),
                    name: "find")
            ),
        ] {
            XCTAssertLessThanOrEqual(size.width, Appearance.panelWidth, name)
            XCTAssertGreaterThan(size.height, 40, name)
        }
        await editing.projections.waitUntilIdle()
        XCTAssertEqual(editing.projections.images.count, 6)
        let sides = try layout(ProjectionPanel(projections: editing.projections, session: session), name: "six-sides")
        XCTAssertEqual(sides.width, ProjectionPanel.width)
        XCTAssertGreaterThan(sides.height, 120)
        let clipboard = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [glass], indices: [0, 0], objects: [])
        editing.acceptProposal(.placement(PlacementPlan(clipboard: clipboard, origin: BlockPosition(x: 1, y: 4, z: 1))))
        editing.setPlacement(creatures: false)
        XCTAssertEqual(editing.preview?.placement?.creatures, false)
        let placement = try layout(PlacementSettings(editing: editing).frame(width: Appearance.panelContentWidth), name: "placement-settings")
        XCTAssertLessThanOrEqual(placement.width, Appearance.panelWidth)
        editing.setPlacement(blocks: false)
        XCTAssertEqual(editing.preview?.placement?.blocks, true, "At least one of blocks or creatures stays on")
        editing.setPlacement(creatures: true)
        editing.cancel()
        session.issues.report("Unable to open A: The world changed while it was read")
        session.issues.report("Save failed: Disk full")
        XCTAssertEqual(try layout(IssuesSheet(log: session.issues), name: "issues").width, 560)
        editing.projections.mode = .model
        XCTAssertEqual(try layout(ProjectionPanel(projections: editing.projections, session: session), name: "selection-3d").width, ProjectionPanel.width)
        let tree = try layout(
            NBTTreePanel(
                text: .constant(#"{id:"minecraft:chest",Items:[{Slot:0b,id:"minecraft:diamond",count:64}],CustomName:"Loot"}"#), expanded: true,
                worker: editing.files
            )
            .frame(width: Appearance.panelWidth - 16), name: "nbt-tree")
        XCTAssertLessThanOrEqual(tree.width, Appearance.panelWidth)
        let goTo = try layout(GoToSheet(session: session), name: "go-to")
        let controls = try layout(ControlsSheet(), name: "controls")
        XCTAssertEqual(goTo.width, 400)
        XCTAssertEqual(controls.width, 560)
        XCTAssertGreaterThan(controls.height, 300)
        XCTAssertLessThanOrEqual(controls.height, 480)
    }
}

@MainActor private final class NBTFocusValues {
    var text = #"{Items:[{id:"minecraft:diamond",Count:7b}]}"#
    let worker = WorkPool(name: "Fields focus fixture", count: 1)
    let input = NBTTreeInput()
}

private struct NBTFocusView: View {
    let values: NBTFocusValues
    let text: String
    var body: some View {
        NBTTreePanel(
            text: .constant(text), expanded: true, fillsSpace: true, focusPath: [.key("Items"), .index(0), .key("Count")], worker: values.worker,
            input: values.input)
    }
}

private final class InterfaceCameraPosition {
    let value: SIMD3<Double>
    init(_ value: SIMD3<Double>) { self.value = value }
}
