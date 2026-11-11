import AppKit
import Assets
import Concurrency
import CoreText
import CryptoKit
import DataUI
import Editing
import Formats
import Meshing
import Metal
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldModel
import XCTest
import simd

@testable import PixelUI
@testable import Shell

@MainActor final class WorkspaceToolDockTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var hostSizes: [ObjectIdentifier: CGSize] = [:]

    func testFrameDeliveryKeepsOnlyTheLatestGeometryAndCancelsRetiredViews() async {
        let delivery = WorkspaceToolFrameDelivery()
        var received: [[String: CGRect]] = []
        for value in 0..<100 {
            delivery.send(["control": CGRect(x: value, y: 0, width: 28, height: 28)]) { received.append($0) }
        }
        XCTAssertTrue(received.isEmpty)
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?["control"]?.minX, 99)
        delivery.send(["retired": .zero]) { received.append($0) }
        delivery.cancel()
        delivery.send(["current": CGRect(x: 10, y: 0, width: 28, height: 28)]) { received.append($0) }
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        XCTAssertEqual(received.count, 2)
        XCTAssertEqual(Set(received[1].keys), ["current"])
    }

    func testHoverPictureStaysOnTheRightWhenNamesAndPropertiesChange() async throws {
        defer { closeHosts() }
        let host = host(Color.clear, size: CGSize(width: TargetMiniInspector.width, height: 72))
        var picture: CGRect?
        for name in ["Birch Log", "A much longer resource name with several words", "Grass Block"] {
            host.rootView = AnyView(
                TargetInspectorContent(
                    name: name, image: nil, status: nil,
                    facts: [.init(title: "Axis", text: "y")], materials: nil, model: AnyView(TargetPictureProbe())
                ).hoverHints())
            await settle(host)
            let view = try XCTUnwrap(descendants(host).first { $0.identifier?.rawValue == "target-picture-probe" })
            let frame = view.convert(view.bounds, to: host)
            XCTAssertEqual(frame.size, CGSize(width: 52, height: 52))
            XCTAssertEqual(frame.maxX, TargetMiniInspector.width - 6, accuracy: 0.5)
            if let picture { XCTAssertEqual(frame, picture) } else { picture = frame }
        }
    }

    private struct TargetPictureProbe: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            view.identifier = NSUserInterfaceItemIdentifier("target-picture-probe")
            return view
        }
        func updateNSView(_ view: NSView, context: Context) {}
    }

    func testSelectionModelSitsBesideTheHUD() {
        for width in [1040.0, 1280, 1600] {
            for height in [480.0, 900] {
                for rightInset in [0.0, 320] {
                    let shown = WorkspaceSelectionLayout(size: CGSize(width: width, height: height), rightInset: rightInset)
                    let hud = CGRect(x: width - rightInset - 8 - WorkspaceSelectionLayout.hudWidth, y: 8, width: WorkspaceSelectionLayout.hudWidth, height: 112)
                    XCTAssertEqual(shown.model.minY, 8)
                    XCTAssertGreaterThanOrEqual(shown.model.width, 156)
                    XCTAssertLessThanOrEqual(shown.model.width, 240)
                    XCTAssertLessThanOrEqual(shown.model.maxX + 8, hud.minX)
                    XCTAssertLessThanOrEqual(shown.model.maxY, height - 8)
                }
            }
        }
    }

    func testRealToolbarKeepsItsControlsVisibleDuringLoadingBesideTheSelectedModel() async throws {
        defer { closeHosts() }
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
        for worldShown in [false, true] {
            if worldShown {
                session.open(world, preparedMaterials: materials)
                await session.waitForOpening()
            }
            let editing = try XCTUnwrap(session.editing)
            if !session.sidePanelsShown { session.toggleSidePanels() }
            session.choosePointerTool(.select)
            editing.select(BlockSelection(.zero, .init(x: 7, y: 2, z: 7)))
            await editing.waitForSelection()
            let progress = LoadingProgress(name: "Save", step: LoadingStep(title: "Writing chunks", completed: 50, total: 100))
            for width in [1040.0, 1280, 1440] {
                for immediate in [true, false] {
                    session.setApplyImmediately(immediate)
                    let host = host(
                        WorkspaceSceneControls(session: session, editing: editing).background(WorkspaceToolbarAttachment(session: session)),
                        size: CGSize(width: width, height: 480), titled: true)
                    host.window?.title = session.title
                    await settle(host)
                    host.window?.setContentSize(CGSize(width: width, height: 480))
                    var model: CGRect?
                    for saving in [false, true] {
                        editing.statusModel.saveProgress = saving ? progress : nil
                        await settle(host)
                        let toolbar = try XCTUnwrap(host.window?.toolbar)
                        let frameView = try XCTUnwrap(host.window?.contentView?.superview)
                        let roots = toolbar.items.compactMap(\.view) + (host.window?.titlebarAccessoryViewControllers.map(\.view) ?? [])
                        let nativeHints = roots.flatMap(hints)
                        func nativeTarget(_ title: String) throws -> HoverHintTarget {
                            try XCTUnwrap(
                                nativeHints.first {
                                    $0.accessibilityHelp()?.hasPrefix(title + "\n") == true || $0.accessibilityHelp()?.hasPrefix(title + " · ") == true
                                }, title)
                        }
                        XCTAssertNil(session.sceneOverlayFrames["overlay.toolbar"])
                        let selected = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection.model"])
                        XCTAssertEqual(host.window?.toolbarStyle, .unifiedCompact)
                        XCTAssertEqual(selected.minY, 8, accuracy: 0.5)
                        if let model { XCTAssertEqual(selected, model) } else { model = selected }
                        let titles =
                            [
                                EditorCommand.undo.hint(in: editing).components(separatedBy: "\n")[0],
                                EditorCommand.redo.hint(in: editing).components(separatedBy: "\n")[0], "\(worldShown ? "Save world" : "Save structure") · ⌘S",
                                "Isolate", "Jigsaw", "Document details", "Frame rate · FPS", "Scene loading", "Hide side panels · ⌘\\",
                            ]
                            + (worldShown ? ["Lighting"] : [])
                        var controls = try titles.map { try nativeTarget($0) }
                        controls += nativeHints.filter { $0.accessibilityHelp()?.hasPrefix("Issues · ") == true }
                        XCTAssertEqual(controls.count, titles.count + 1)
                        for control in controls {
                            let frame = control.convert(control.bounds, to: frameView)
                            if control.window === host.window, !control.visibleRect.isEmpty {
                                XCTAssertFalse(
                                    frame.intersects(host.convert(host.bounds, to: frameView)),
                                    "\(control.accessibilityHelp() ?? "Control") · \(frame) · scene \(host.convert(host.bounds, to: frameView)) · width \(width)"
                                )
                            }
                            XCTAssertEqual(control.bounds.height, Appearance.controlHeight, accuracy: 0.5)
                        }
                        let status = try nativeTarget("Scene loading")
                        XCTAssertTrue(status.window === host.window)
                        XCTAssertEqual(status.visibleRect.size, status.bounds.size)
                        XCTAssertEqual(status.bounds.height, Appearance.controlHeight, accuracy: 0.5)
                        XCTAssertEqual(status.bounds.width, 152, accuracy: 0.5)
                        XCTAssertEqual(try nativeTarget("Frame rate · FPS").bounds.width, 48, accuracy: 0.5)
                        for item in toolbar.items { XCTAssertNotNil(item.menuFormRepresentation) }
                        if worldShown, width == 1040, !immediate {
                            XCTAssertLessThan(toolbar.visibleItems?.count ?? toolbar.items.count, toolbar.items.count)
                        }
                        if saving {
                            XCTAssertFalse(status.accessibilityHelp()?.contains("Writing chunks") == true)
                            let save = try nativeTarget("\(worldShown ? "Save world" : "Save structure") · ⌘S")
                            XCTAssertTrue(save.accessibilityHelp()?.contains("Writing chunks") == true)
                        }
                        try snapshot(
                            frameView,
                            name:
                                "toolbar-\(worldShown ? "world" : "structure")-\(Int(width))-\(immediate ? "immediate" : "preview")-\(saving ? "saving" : "ready")",
                            scale: 1)
                    }
                    editing.statusModel.saveProgress = nil
                    host.rootView = AnyView(EmptyView())
                }
            }
        }
        await session.shutdown()
    }

    func testContextHitFramesKeepGapsAndClippedControlsInTheScene() {
        let frames = WorkspaceToolDock.visibleFrames([
            "layout.context": CGRect(x: 100, y: 50, width: 200, height: 80),
            "overlay.context.first": CGRect(x: 108, y: 42, width: 28, height: 28),
            "overlay.context.second": CGRect(x: 148, y: 50, width: 28, height: 28),
            "overlay.context.hidden": CGRect(x: 108, y: 140, width: 28, height: 28),
            "layout.context.scroll": CGRect(x: 100, y: 90, width: 200, height: 40),
            "overlay.context.scroll.hidden": CGRect(x: 108, y: 60, width: 28, height: 28),
            "overlay.context.scroll.visible": CGRect(x: 108, y: 82, width: 28, height: 28),
            "anchor.Select": CGRect(x: 8, y: 52, width: 28, height: 28),
        ])
        XCTAssertEqual(frames["overlay.context.first"], CGRect(x: 108, y: 50, width: 28, height: 20))
        XCTAssertNil(frames["overlay.context.hidden"])
        XCTAssertNil(frames["overlay.context.scroll.hidden"])
        XCTAssertEqual(frames["overlay.context.scroll.visible"], CGRect(x: 108, y: 90, width: 28, height: 20))
        XCTAssertEqual(frames["anchor.Select"], CGRect(x: 8, y: 52, width: 28, height: 28))
        let controls = frames.filter { $0.key.hasPrefix("overlay.context.") }.map(\.value)
        XCTAssertFalse(controls.contains { $0.contains(CGPoint(x: 142, y: 60)) })
    }

    func testSelectionPreviewOwnsItsControlsAndTabKeepsItTurning() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.select(BlockSelection(.zero, .init(x: 7, y: 2, z: 7)))
        await editing.waitForSelection()
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            session.toolControlsContext = session.activeToolControlsContext
            session.toolControlsShown = false
            let host = host(WorkspaceView(session: session), size: size)
            await settle(host)
            let initial = hints(host)
            XCTAssertFalse(initial.contains { $0.accessibilityHelp()?.hasPrefix("Corner ") == true })
            XCTAssertFalse(initial.contains { $0.accessibilityHelp()?.contains("90° around") == true })
            XCTAssertFalse(initial.contains { $0.accessibilityHelp()?.hasPrefix("More workspace controls\n") == true })
            let copy = initial.filter { $0.accessibilityHelp()?.hasPrefix("Copy to Isolate\n") == true }
            XCTAssertEqual(copy.count, 1)
            XCTAssertEqual(try XCTUnwrap(copy.first).bounds.size, CGSize(width: 28, height: 28))
            let canvas = try XCTUnwrap(descendants(host).compactMap { $0 as? SelectionModelCanvas }.first)
            let model = canvas.convert(canvas.bounds, to: host)
            let reset = try target("Reset view", in: host)
            let pause = try target("Pause preview rotation", in: host)
            let details = try ["Original textures", "About this selection", "Detailed analysis"].map { try target($0, in: host) }
            let resetFrame = reset.convert(reset.bounds, to: host)
            for control in [reset, pause] + details {
                XCTAssertTrue(model.contains(control.convert(control.bounds, to: host)))
                XCTAssertEqual(control.bounds.size, CGSize(width: 28, height: 28))
            }
            let detailFrames = details.map { $0.convert($0.bounds, to: host) }
            XCTAssertEqual(Set(detailFrames.map(\.minY)).count, 1)
            for (first, second) in zip(detailFrames, detailFrames.dropFirst()) { XCTAssertEqual(first.maxX + 4, second.minX, accuracy: 0.5) }
            XCTAssertEqual(detailFrames[0].minY, resetFrame.minY, accuracy: 0.5)
            let fixedModel = try XCTUnwrap(
                session.sceneOverlayFrames["overlay.selection.model"], session.sceneOverlayFrames.keys.sorted().joined(separator: ", "))
            XCTAssertEqual(fixedModel.minY, 8, accuracy: 0.5)
            XCTAssertEqual(fixedModel.maxX, size.width - session.sceneRightPanelWidth - 16 - WorkspaceSelectionLayout.hudWidth, accuracy: 0.5)
            for position in [SIMD3<Double>(1, 2, 3), SIMD3(-12345.6, 123.4, -98765.4), SIMD3(12345678.9, -123.4, 9876543.2)] {
                session.camera.position = position
                await settle(host)
                XCTAssertEqual(session.sceneOverlayFrames["overlay.selection.model"], fixedModel)
            }
            for title in ["Isolate", "Jigsaw", "Document details", "Frame rate · FPS"] {
                let control = try target(title, in: host)
                let frame = control.convert(control.bounds, to: host)
                XCTAssertGreaterThanOrEqual(frame.minX, 0)
                XCTAssertLessThanOrEqual(frame.maxX, size.width - session.sceneRightPanelWidth)
                XCTAssertFalse(frame.intersects(model))
            }
            try snapshot(host, name: "select-preview-\(Int(size.width))-closed", scale: 1)
            session.toggleToolControls()
            await settle(host)
            let options = hints(host)
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.hasPrefix("Corner ") == true })
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.contains("90° around") == true })
            XCTAssertEqual(descendants(host).compactMap { $0 as? SelectionCornerLabels }.count, 1)
            XCTAssertEqual(descendants(host).compactMap { $0 as? PlacementGizmo }.count, 1)
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.hasPrefix("Selected region · ") == true })
            XCTAssertEqual(options.filter { $0.accessibilityHelp()?.hasPrefix("Reset view\n") == true }.count, 1)
            XCTAssertEqual(options.filter { $0.accessibilityHelp()?.hasPrefix("About this selection\n") == true }.count, 1)
            try snapshot(host, name: "select-preview-\(Int(size.width))-options", scale: 2)
            session.openSelectionInspector(.info)
            await settle(host)
            XCTAssertEqual(session.selectionInspectorPage, .info)
            XCTAssertTrue(session.toolControlsShown)
            session.toggleLook()
            await settle(host)
            XCTAssertTrue(session.isFlying)
            XCTAssertTrue(canvas.allowsRotation)
            canvas.reduceMotion = false
            editing.projections.rotationPaused = false
            let orbit = editing.projections.orbit
            XCTAssertTrue(canvas.advanceMotion(at: 500))
            XCTAssertTrue(canvas.advanceMotion(at: 500.05))
            XCTAssertNotEqual(editing.projections.orbit, orbit)
            editing.projections.rotationPaused = true
            XCTAssertFalse(canvas.advanceMotion(at: 500.1))
            session.toggleLook()
            await settle(host)
            XCTAssertFalse(session.isFlying)
            XCTAssertTrue(editing.projections.rotationPaused)
            editing.projections.rotationPaused = false
            session.openSelectionInspector(.info)
            XCTAssertEqual(session.selectionInspectorPage, .model)
            host.rootView = AnyView(EmptyView())
        }
        await session.shutdown()
    }

    func testFlyAndTabPreservePendingPlacementSelectionCameraAndToolContexts() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.chooseFly()
        let host = host(WorkspaceView(session: session), size: .init(width: 1040, height: 650))
        await settle(host)
        session.choosePointerTool(.select)
        await settle(host)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close selection controls\n") == true })
        session.choosePointerTool(.paint)
        editing.retainClipboard(fixture.value)
        session.pasteClipboard()
        editing.setPlacementCoordinate(.x, to: 3)
        let placement = try XCTUnwrap(editing.preview?.placement)
        let selection = editing.selection
        let camera = session.cameraPresentation
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        session.toolControlsShown = true
        await settle(host)
        for select in [false, true] {
            session.chooseFly()
            await settle(host)
            XCTAssertTrue(session.isFlying)
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close paint controls\n") == true })
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
            session.choosePointerTool(select ? .select : .paint)
            await settle(host)
            XCTAssertFalse(session.isFlying)
            XCTAssertEqual(editing.preview?.placement?.origin, placement.origin)
            XCTAssertEqual(editing.preview?.placement?.clipboard.indices, placement.clipboard.indices)
            XCTAssertEqual(editing.preview?.placement?.clipboard.palette, placement.clipboard.palette)
            XCTAssertEqual(editing.selection, selection)
            XCTAssertEqual(session.selectedPointerTool, select ? .select : .paint)
            XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
            session.toggleLook()
            XCTAssertTrue(session.isFlying)
            session.toggleLook()
            XCTAssertFalse(session.isFlying)
            XCTAssertEqual(editing.preview?.placement?.origin, placement.origin)
            XCTAssertEqual(session.cameraPresentation, camera)
        }
        editing.setPlacementCoordinate(.x, to: 4)
        XCTAssertEqual(editing.preview?.placement?.origin.x, 4)
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testCompactContextsFitTheRealSceneAtBothWindowSizesAndPixelScales() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture(size: .init(32, 12, 32))
        defer { fixture.remove() }
        let scene = try decorate(fixture)
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.issues.report("Preview issue for the Issues control contrast check.")
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let images = try await NativeCommandTestImages.load().images
        if let font = PixelUI.bundle.url(forResource: "Monocraft", withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL, .process, nil) }
        let materials = try XCTUnwrap(editing.exportMaterials)
        let packets = try await Task.detached {
            let columns = try ClipboardColumns.build(scene, at: .zero)
            return try columns.keys.sorted().map { address in
                let column = columns[address]!
                let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { key in columns[key].map { (key, $0) } })
                let packet = TerrainMesher.build(column, neighbors: neighbors, materials: materials)
                return try ObjectMesher(library: XCTUnwrap(materials.objects), materials: materials).attach(to: packet, column: column)
            }
        }.value
        let renderer = try XCTUnwrap(session.renderer)
        let prepared = try await renderer.prepareIsolation(packets)
        session.camera.position = .init(20, 14, -17)
        session.camera.yaw = 13
        session.camera.pitch = 22
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            session.sceneViewportSize = size
            for mode in ["Select", "Paint", "Terrain"] {
                if mode == "Select" {
                    session.choosePointerTool(.select)
                    let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, scene.entities ?? [])).first)
                    editing.select(cow)
                    await editing.waitForSelection()
                } else {
                    session.choosePointerTool(.paint, terrain: mode == "Terrain")
                }
                let viewport = MetalViewport(session: session)
                viewport.frame = CGRect(origin: .zero, size: size)
                let texture = try SceneCapture.texture(in: session, width: Int(size.width) * 2, height: Int(size.height) * 2)
                let camera = CameraSnapshot(
                    position: session.camera.position, forward: session.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
                let capturedCamera = CameraPresentation(session.camera)
                var frame = viewport.sceneFrame(texture: texture, camera: camera)
                frame.isolation = scene.selection(at: .zero)
                frame.isolatedTerrain = prepared
                frame.view.dayTime = mode == "Terrain" ? 18000 : 6000
                frame.view.savedLighting = false
                frame.view.distanceFog = false
                frame.view.animatedTextures = false
                frame.time = 0
                let pixels = try await SceneCapture.pixels(frame, in: session)
                XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).allSatisfy { pixels[$0] == 255 }, "Scene overlays must preserve the opaque frame alpha")
                XCTAssertEqual(frame.visibleArea, SIMD4<Int>(0, 0, Int(size.width - 320) * 2, Int(size.height) * 2))
                let background = try cgImage(pixels, width: texture.width, height: texture.height)
                if mode == "Paint", size.width == 1040 { try rawSnapshot(background) }
                let host = host(
                    ZStack {
                        Image(decorative: background, scale: 2).resizable().interpolation(.none)
                        WorkspaceSceneControls(session: session, editing: editing)
                    }.environment(\.actionIconImages, images), size: size)
                await settle(host)
                if mode == "Select" {
                    try verifyControlHit("Selection options", in: host)
                    session.toggleToolControls()
                    await settle(host)
                    XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close selection controls\n") == true })
                    try verifyControlHit("Selection options", in: host)
                    session.toggleSidePanels()
                    await settle(host)
                    session.toggleSidePanels()
                    await settle(host)
                    XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close selection controls\n") == true })
                    try verifyControlHit("Selection options", in: host)
                }
                XCTAssertEqual(session.cameraPresentation, capturedCamera)
                let targets = hints(host)
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Issues · 1\n") == true })
                let primary = try ["Fly · Tab", "Select", "Paint", "Erase", "Terrain", "Search", "Wiki"].map { name in
                    let target = try XCTUnwrap(targets.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true })
                    return target.convert(target.bounds, to: host)
                }
                for rect in primary {
                    XCTAssertEqual(rect.width, 28, accuracy: 0.5)
                    XCTAssertEqual(rect.height, 28, accuracy: 0.5)
                    XCTAssertEqual(rect.midX, primary[0].midX, accuracy: 0.5)
                    XCTAssertGreaterThanOrEqual(rect.minX, 8)
                    XCTAssertLessThanOrEqual(rect.maxX, 44)
                }
                XCTAssertLessThan(primary[0].minY, primary[1].minY)
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Cursor · Tab\n") == true })
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Individual\n") == true })
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Structure\n") == true })
                XCTAssertEqual(session.scenePanelWidth, 0)
                XCTAssertEqual(session.sceneRightPanelWidth, 320)
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Clear selection or close tool · Esc\n") == true })
                XCTAssertGreaterThanOrEqual(session.sceneOverlayExclusions.count, 3)
                for rect in session.sceneOverlayExclusions {
                    XCTAssertGreaterThanOrEqual(rect.minY, 0)
                    XCTAssertLessThanOrEqual(rect.maxY, size.height + 0.5)
                    XCTAssertLessThanOrEqual(rect.maxX, size.width - 320)
                    XCTAssertFalse(rect.width >= 300 && rect.height >= size.height - 16, "No full-height left sidebar")
                }
                if mode == "Paint" || mode == "Terrain" {
                    XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Corner ") == true })
                }
                if mode == "Paint" {
                    let cells = targets.filter { abs($0.bounds.width - 48) < 0.5 && abs($0.bounds.height - 62) < 0.5 }
                    let whole = cells.filter { $0.visibleRect.width >= 47.5 && $0.visibleRect.height >= 61.5 }
                    XCTAssertGreaterThanOrEqual(whole.count, 10, "Paint must show at least two complete rows without shrinking the cards")
                    for title in ["Frame selection · F", "Zoom in", "Zoom out"] {
                        let button = try target(title, in: host)
                        XCTAssertLessThanOrEqual(button.convert(button.bounds, to: host).maxX, 88)
                    }
                }
                for scale in [1, 2] {
                    try snapshot(host, name: "tool-dock-\(Int(size.width))x\(Int(size.height))-\(mode.lowercased())-\(scale)x", scale: scale)
                }
                host.rootView = AnyView(EmptyView())
            }
        }
        let after = await editing.document.revision
        XCTAssertEqual(after, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testTransparentGapsReachTheViewportAndClosingDataKeepsPendingInput() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:skeleton")
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let size = CGSize(width: 1040, height: 650)
        session.choosePointerTool(.select)
        session.clearSelection()
        let host = host(WorkspaceView(session: session), size: size)
        await settle(host)
        let paint = try target("Paint", in: host)
        let erase = try target("Erase", in: host)
        let a = paint.convert(paint.bounds, to: host)
        let b = erase.convert(erase.bounds, to: host)
        let cancel = try target("Clear selection or close tool · Esc", in: host)
        let options = try target("Selection options", in: host)
        let c = cancel.convert(cancel.bounds, to: host)
        let d = options.convert(options.bounds, to: host)
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        for point in [CGPoint(x: a.midX, y: (a.midY + b.midY) / 2), CGPoint(x: c.midX, y: (c.midY + d.midY) / 2), CGPoint(x: 46, y: a.midY)] {
            let hit = host.hitTest(host.convert(point, to: host.superview))
            XCTAssertTrue(
                hit === viewport || hit?.isDescendant(of: viewport) == true, "Tool gaps must reach the scene at \(point); hit: \(String(describing: hit))")
            XCTAssertTrue(viewport.pointsAtScene(host.convert(point, to: nil)))
        }
        let skeleton = try XCTUnwrap(WorldEntity.read(.list(type: 10, fixture.value.entities ?? [])).first)
        editing.select(skeleton)
        await editing.waitForSelection()
        session.choosePointerTool(.paint)
        await settle(host)
        XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Equipment\n") == true })
        session.choosePointerTool(.select)
        let point = BlockPosition(x: 5, y: 1, z: 5)
        editing.choose(point, extending: false)
        await editing.waitForSelection()
        session.openDataEditor()
        await editing.waitForDataChange()
        await settle(host)
        let pending = "{id:'minecraft:chest',CustomChest:101L,Items:[]}"
        editing.objectModel.objectNBT = pending
        try snapshot(host, name: "tool-dock-1040x650-data-1x", scale: 1)
        try verifyControlHit("Close data controls", in: host, session: session)
        session.closeToolControls()
        await settle(host)
        XCTAssertNil(session.dataEditor)
        XCTAssertEqual(editing.objectModel.objectNBT, pending)
        XCTAssertEqual(editing.selection?.lower, point)
        XCTAssertNil(editing.preview)
        await session.shutdown()
    }

    func testOpeningAndFrameSelectionFitTheAsymmetricVisibleSceneInTallWindows() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture(size: .init(64, 4, 8))
        defer { fixture.remove() }
        let session = fixture.session
        session.sceneViewportSize = CGSize(width: 1040, height: 900)
        await fixture.open()
        let editing = try XCTUnwrap(session.editing)
        try assertFits(fixture.value.selection(at: .zero), in: session.sceneViewportSize, session: session)
        let box = BlockSelection(.zero, .init(x: 63, y: 0, z: 0))
        editing.select(box)
        await editing.waitForSelection()
        for height in [480.0, 650, 900] {
            let size = CGSize(width: 1040, height: height)
            session.sceneViewportSize = size
            session.camera.yaw = 0
            session.camera.pitch = 0
            session.frameSelection()
            await session.waitForFraming()
            try assertFits(box, in: size, session: session)
        }
        session.choosePointerTool(.select)
        let wide = CGSize(width: 1440, height: 480)
        let layout = WorkspaceSelectionLayout(size: wide, rightInset: 320)
        let options = CGRect(x: 128, y: 84, width: 304, height: 180)
        let overlays = [
            "overlay.tools": CGRect(x: 8, y: 52, width: 36, height: 300),
            "overlay.actions": CGRect(x: 48, y: 84, width: 68, height: 300),
            "overlay.context.options": options,
            "overlay.selection.model": layout.model,
            "overlay.selection.controls.preview": CGRect(x: layout.model.maxX - 72, y: layout.model.minY + 4, width: 68, height: 36),
            "overlay.selection.controls.details": CGRect(x: layout.model.maxX - 104, y: layout.model.maxY - 40, width: 100, height: 36),
        ]
        session.sceneViewportSize = wide
        session.toolControlsShown = true
        session.toolControlsContext = session.activeToolControlsContext
        session.sceneOverlayFrames = overlays
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: wide, session: session, left: options.maxX, right: wide.width - layout.model.minX + 8)
        session.camera.position.x += 5
        session.frameSelection()
        session.sceneOverlayFrames["overlay.target"] = CGRect(x: 872, y: 180, width: TargetMiniInspector.width, height: 72)
        await session.waitForFraming()
        try assertFits(box, in: wide, session: session, left: options.maxX, right: wide.width - layout.model.minX + 8)
        let beforeRemoval = session.cameraPresentation
        session.sceneOverlayFrames = overlays.filter { !$0.key.hasPrefix("overlay.selection.") }
        XCTAssertEqual(session.cameraPresentation, beforeRemoval)
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: wide, session: session, left: options.maxX)
        session.camera.position.x += 5
        let beforeAppearance = session.cameraPresentation
        session.frameSelection()
        session.sceneOverlayFrames = overlays
        await session.waitForFraming()
        XCTAssertEqual(session.cameraPresentation, beforeAppearance, "An arriving overlay rejects an in-flight fit for the old free area")
        let narrow = CGSize(width: 1040, height: 480)
        let narrowLayout = WorkspaceSelectionLayout(size: narrow, rightInset: 320)
        session.sceneViewportSize = narrow
        session.sceneOverlayFrames["overlay.selection.model"] = narrowLayout.model
        for (key, rect) in overlays where key.hasPrefix("overlay.selection.controls.") {
            session.sceneOverlayFrames[key] = CGRect(
                x: narrowLayout.model.minX, y: rect.minY, width: min(rect.width, narrowLayout.model.width), height: rect.height)
        }
        session.sceneOverlayFrames["overlay.context.options"] = CGRect(x: 128, y: 296, width: 304, height: 176)
        let obstructed = session.cameraPresentation
        session.frameSelection()
        await session.waitForFraming()
        XCTAssertEqual(session.cameraPresentation, obstructed)
        XCTAssertEqual(editing.selection, box)
        XCTAssertEqual(session.framingMessage, "Close selection options or hide side panels to frame the selection.")
        session.toolControlsShown = false
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: narrow, session: session, left: 124, right: narrow.width - narrowLayout.model.minX + 8)
        let beforeHiding = session.cameraPresentation
        session.toggleSidePanels()
        XCTAssertEqual(session.cameraPresentation, beforeHiding)
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: narrow, session: session, right: 0)
        session.revealSidePanels()
        session.sceneOverlayFrames = [:]
        let size = CGSize(width: 1440, height: 650)
        session.sceneViewportSize = size
        let host = host(WorkspaceView(session: session), size: size)
        await settle(host)
        let before = session.cameraPresentation
        session.openSelectionInspector(.info)
        await settle(host)
        XCTAssertEqual(session.cameraPresentation, before)
        let contextFrames = session.sceneOverlayFrames.filter { $0.key.hasPrefix("overlay.context.") }.map(\.value)
        XCTAssertFalse(contextFrames.isEmpty)
        let context = contextFrames.reduce(CGRect.null) { $0.union($1) }
        let selection = session.sceneOverlayFrames.filter { $0.key.hasPrefix("overlay.selection.") }.values.reduce(CGRect.null) { $0.union($1) }
        XCTAssertFalse(selection.isNull)
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: size, session: session, left: context.maxX, right: size.width - selection.minX + 8)
        XCTAssertEqual(session.scenePanelWidth, 0)
        session.camera.position.x += 5
        let pending = session.cameraPresentation
        session.frameSelection()
        session.closeToolControls()
        await session.waitForFraming()
        await settle(host)
        XCTAssertEqual(session.cameraPresentation, pending, "Closing the context rejects an in-flight fit without moving the camera")
        XCTAssertFalse(session.sceneOverlayFrames.keys.contains { $0.hasPrefix("overlay.context") })
        await session.shutdown()
    }

    private func assertFits(_ box: BlockSelection, in size: CGSize, session: DocumentSession, left: CGFloat = 0, right: CGFloat = 320) throws {
        let camera = CameraSnapshot(position: session.camera.position, forward: session.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
        let dimensions = SIMD3<Double>(box.dimensions)
        let center = try XCTUnwrap(camera.project(box.lower.vector + dimensions / 2))
        XCTAssertEqual((Double(center.x) + 1) * size.width / 2, (left + size.width - right) / 2, accuracy: 0.5)
        for mask in 0..<8 {
            let point = box.lower.vector + SIMD3<Double>(mask & 1 == 0 ? 0 : dimensions.x, mask & 2 == 0 ? 0 : dimensions.y, mask & 4 == 0 ? 0 : dimensions.z)
            let projected = try XCTUnwrap(camera.project(point))
            let x = (Double(projected.x) + 1) * size.width / 2
            XCTAssertGreaterThanOrEqual(x, left)
            XCTAssertLessThanOrEqual(x, size.width - right)
            XCTAssertGreaterThanOrEqual(projected.y, -1)
            XCTAssertLessThanOrEqual(projected.y, 1)
        }
    }

    private func host(_ content: some View, size: CGSize, titled: Bool = false) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink)
                    .preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle()).disclosureGroupStyle(PixelDisclosureStyle())
                    .hoverHints()))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: titled ? [.titled, .resizable] : .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = host
        windows.append(window)
        hostSizes[ObjectIdentifier(host)] = size
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func closeHosts() {
        for window in windows {
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        hostSizes.removeAll()
    }

    private func settle(_ host: NSView) async {
        for _ in 0..<30 {
            if let size = hostSizes[ObjectIdentifier(host)], host.frame.size != size { host.window?.setContentSize(size) }
            host.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    private func hints(_ view: NSView) -> [HoverHintTarget] {
        let chrome =
            view.window?.contentView === view
            ? (view.window?.toolbar?.items.compactMap(\.view) ?? []) + (view.window?.titlebarAccessoryViewControllers.map(\.view) ?? []) : []
        return (descendants(view) + chrome.flatMap(descendants)).compactMap { $0 as? HoverHintTarget }
    }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func target(_ title: String, in host: NSView) throws -> HoverHintTarget {
        try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true })
    }

    private func verifyControlHit(_ title: String, in host: NSView, session: DocumentSession? = nil) throws {
        let control = try target(title, in: host)
        let point = control.convert(CGPoint(x: control.bounds.midX, y: control.bounds.midY), to: host)
        let hit = try XCTUnwrap(host.hitTest(host.convert(point, to: host.superview)), title)
        let detail =
            "\(title) · point \(point) · frame \(control.convert(control.bounds,to: host)) · exclusions \(session?.sceneOverlayExclusions ?? []) · hit \(type(of: hit))"
        XCTAssertFalse(hit is MetalViewport, detail)
        if let viewport = descendants(host).compactMap({ $0 as? MetalViewport }).first {
            XCTAssertFalse(hit.isDescendant(of: viewport), detail)
            XCTAssertFalse(viewport.pointsAtScene(host.convert(point, to: nil)), detail)
        }
    }

    private func rawSnapshot(_ image: CGImage) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        let folder = URL(fileURLWithPath: directory)
        let bitmap = NSBitmapImageRep(cgImage: image)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("raw-scene-1040x480-paint-2x.png"))
        let library = try XCTUnwrap(RenderingResources.bundle.url(forResource: "default", withExtension: "metallib"))
        let digest = SHA256.hash(data: try Data(contentsOf: library)).map { String(format: "%02x", $0) }.joined()
        let metadata = ["bundle": RenderingResources.bundle.bundleURL.path, "metallib": library.path, "metallib_sha256": digest]
        try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(
            to: folder.appendingPathComponent("render-library.json"))
    }

    private func cgImage(_ pixels: [UInt8], width: Int, height: Int) throws -> CGImage {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        return try XCTUnwrap(
            CGImage(
                width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue).union(.byteOrder32Little),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    private func snapshot(_ host: NSView, name: String, scale: Int) throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else { return }
        try autoreleasepool {
            let bitmap = try XCTUnwrap(
                NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * scale, pixelsHigh: Int(host.bounds.height) * scale,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
        }
    }

    private func decorate(_ fixture: EditorFeedbackFixture) throws -> BlockClipboard {
        let size = fixture.value.size
        let names = ["air", "grass_block", "oak_planks", "oak_log", "glass", "cobblestone", "oak_leaves"]
        let palette = names.map { BlockState(name: "minecraft:" + $0, properties: [:]) }
        var cells = [UInt32](repeating: 0, count: size.x * size.y * size.z)
        func set(_ x: Int, _ y: Int, _ z: Int, _ value: UInt32) { cells[x + z * size.x + y * size.x * size.z] = value }
        for z in 0..<32 { for x in 0..<32 { set(x, 0, z, 1) } }
        for y in 1...5 {
            for z in 8...17 {
                for x in 8...18 where x == 8 || x == 18 || z == 8 || z == 17 {
                    set(x, y, z, (y == 2 || y == 3) && (x == 11 || x == 12 || x == 14 || x == 15) ? 4 : 2)
                }
            }
        }
        for z in 7...18 { for x in 7...19 { set(x, 6, z, 3) } }
        for z in 1...24 { for x in 19...21 { set(x, 0, z, 5) } }
        for y in 1...4 { set(25, y, 21, 3) }
        for y in 4...6 { for z in 19...23 { for x in 23...27 { set(x, y, z, 6) } } }
        let value = BlockClipboard(dataVersion: 3955, size: size, palette: palette, indices: cells, objects: [], entities: fixture.value.entities)
        try StructureFormat.write(value, to: fixture.file)
        return value
    }
}
