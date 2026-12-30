import AppKit
import Assets
import Concurrency
import CryptoKit
import Editing
import Formats
import Maps
import MapsCore
import Meshing
import Metal
import Rendering
import SwiftUI
import TestSupport
import Voxel
import WorldFiles
import WorldModel
import XCTest
import simd

@testable import DataUI
@testable import PixelUI
@testable import Shell

private struct PlacementGizmoCapture: NSViewRepresentable {
    let gizmo: PlacementGizmo
    func makeNSView(context: Context) -> PlacementGizmo { gizmo }
    func updateNSView(_ view: PlacementGizmo, context: Context) {}
}

private struct CapturedWorkspaceControls: View {
    @Bindable var session: DocumentSession
    let editing: EditingSession
    let background: CGImage

    var body: some View {
        WorkspaceSplitView(shown: session.sidePanelsShown, preferredWidth: session.preferences.sidebarWidth, resized: { session.preferences.sidebarWidth = $0 })
        {
            ZStack {
                Image(decorative: background, scale: 2).resizable().interpolation(.none)
                WorkspaceSceneControls(session: session, editing: editing)
            }.onGeometryChange(for: CGSize.self) {
                $0.size
            } action: {
                session.sceneViewportSize = $0
            }
        } panel: {
            GeometryReader { geometry in
                WorkspaceMaps(session: session, height: geometry.size.height, width: geometry.size.width)
            }
        }.background(WorkspaceToolbarAttachment(session: session))
    }
}

@MainActor final class WorkspaceToolDockTests: XCTestCase {
    private var windows: [NSWindow] = []
    private var hostSizes: [ObjectIdentifier: CGSize] = [:]

    func testCapturePinnedPlacementWorkflow() async throws {
        guard let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] else {
            throw XCTSkip("Set STRUCTURA_INTERFACE_SNAPSHOTS to capture the placement workflow")
        }
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture(size: .init(128, 16, 96))
        defer { fixture.remove() }
        let decorated = try decorate(fixture)
        var indices = decorated.indices
        for z in 0..<decorated.size.z { for x in 0..<decorated.size.x { indices[x + z * decorated.size.x] = 1 } }
        var scene = BlockClipboard(dataVersion: decorated.dataVersion, size: decorated.size, palette: decorated.palette, indices: indices, objects: [])
        let world = fixture.root.appendingPathComponent("Preview Meadow")
        try FileManager.default.createDirectory(at: world, withIntermediateDirectories: true)
        let columns = try ClipboardColumns.build(scene, at: .zero)
        let roots = try columns.mapValues { column in
            let sections = column.sections.keys.sorted().map { y -> NBT in
                .compound([
                    "Y": .byte(Int8(y)), "block_states": AnvilWriter.blockStates(column.sections[y]!),
                    "biomes": .compound(["palette": .list(type: 8, [.string("minecraft:plains")])]),
                    "SkyLight": .bytes(Data(repeating: 255, count: 2048)), "BlockLight": .bytes(Data(repeating: 0, count: 2048)),
                ])
            }
            return try NBTWriter.encode(
                .compound([
                    "DataVersion": .int(3955), "xPos": .int(Int32(column.address.x)), "zPos": .int(Int32(column.address.z)),
                    "Status": .string("minecraft:full"), "sections": .list(type: 10, sections), "block_entities": .list(type: 10, []),
                ]))
        }
        try AnvilWriter.write(roots, to: world.appendingPathComponent("region"))
        let level = NBT.compound(["Data": .compound(["DataVersion": .int(3955), "LevelName": .string("Preview Meadow")])])
        try Deflater.encode(NBTWriter.encode(level), gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = fixture.session
        let materials = try await Task.detached { try TestResources.materials() }.value
        session.open(world, preparedMaterials: materials)
        await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        XCTAssertNil(editing.structure)
        session.viewOptions.savedLighting = false
        session.viewOptions.dayTime = 6000
        session.viewOptions.clouds = false
        session.viewOptions.distanceFog = false
        session.viewOptions.weatherMode = .clear
        session.setApplyImmediately(false)
        editing.select(BlockSelection(.init(x: 7, y: 1, z: 7), .init(x: 19, y: 6, z: 18)))
        session.copySelection()
        await editing.waitForAction()
        session.pasteClipboard()
        session.camera.position = .init(80, 42, -35)
        let direction = SIMD3<Double>(30, 3, 20) - session.camera.position
        session.camera.yaw = atan2(-direction.x, direction.z) * 180 / .pi
        session.camera.pitch = atan2(-direction.y, hypot(direction.x, direction.z)) * 180 / .pi
        editing.projections.shown = true
        editing.projections.mode = .model
        session.maps.update(position: session.camera.position, sideVisible: true, force: true)
        for projection in [OrthographicProjection.top, .north, .east] {
            session.maps.miniCenters[projection] = SIMD3(32, 3, 24)
            session.maps.miniSpans[projection] = 48
        }
        await session.maps.waitUntilIdle()
        let size = CGSize(width: 1440, height: 900)
        session.sceneViewportSize = size
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(origin: .zero, size: size)
        viewport.layout()
        let images = try await NativeCommandTestImages.load().images
        let renderer = try XCTUnwrap(session.renderer)
        let ray = BlockRay(origin: SIMD3(33.5, 20, 8.5), direction: SIMD3(0, -1, 0))
        for (index, name) in ["placement-01-hover", "placement-02-pinned", "placement-03-next-copy"].enumerated() {
            if index == 0 {
                editing.trackPlacement(ray)
                await editing.placement.waitForTracking()
            } else if index == 1 {
                XCTAssertTrue(editing.beginStructureStroke(ray))
                editing.releaseStructureStroke(ray)
                await editing.placement.waitForStamping()
                await editing.previewWork.wait()
                await editing.rotationWork.wait()
                editing.transformAxis = .y
                editing.transform(mirror: false)
                await editing.blockTransform.waitUntilIdle()
                let origin = try XCTUnwrap(editing.preview?.placement?.origin)
                editing.blockTransform.move(origin + SIMD3(2, 0, 1), in: editing)
                editing.blockTransform.finish(in: editing)
                await editing.blockTransform.waitUntilIdle()
                XCTAssertTrue(editing.placement.pinnedCopy)
            } else {
                editing.apply()
                await editing.waitForAction()
                XCTAssertNil(editing.preview)
                XCTAssertTrue(EditorCommand.save.enabled(in: session))
                scene = try await editing.document.readSelection(scene.selection(at: .zero))
                editing.trackPlacement(BlockRay(origin: SIMD3(46.5, 20, 28.5), direction: SIMD3(0, -1, 0)))
                await editing.placement.waitForTracking()
            }
            await editing.previewWork.wait()
            await editing.rotationWork.wait()
            await editing.projections.waitUntilIdle()
            await session.maps.waitUntilIdle()
            XCTAssertNil(editing.previewFailure)
            let currentScene = scene
            let packets = try await Task.detached {
                let columns = try ClipboardColumns.build(currentScene, at: .zero)
                return columns.keys.sorted().map { address in
                    let column = columns[address]!
                    let neighbors = Dictionary(uniqueKeysWithValues: address.neighbors.compactMap { key in columns[key].map { (key, $0) } })
                    return TerrainMesher.build(column, neighbors: neighbors, materials: materials)
                }
            }.value
            let prepared = try await renderer.prepareIsolation(packets)
            let texture = try SceneCapture.texture(in: session, width: Int(size.width) * 2, height: Int(size.height) * 2)
            let camera = CameraSnapshot(
                position: session.camera.position, forward: session.camera.forward, aspect: Float(size.width / size.height), inputAt: nil)
            var frame = viewport.sceneFrame(texture: texture, camera: camera)
            frame.isolation = scene.selection(at: .zero)
            frame.isolatedTerrain = prepared
            frame.view.animatedTextures = false
            frame.time = 0
            XCTAssertEqual(frame.stampBounds.count, 1)
            let pixels = try await SceneCapture.pixels(frame, in: session)
            let background = try cgImage(pixels, width: texture.width, height: texture.height)
            let host = host(
                ZStack {
                    Image(decorative: background, scale: 2).resizable().interpolation(.none)
                    PlacementGizmoCapture(gizmo: viewport.gizmo)
                    WorkspaceSceneControls(session: session, editing: editing)
                }.environment(\.actionIconImages, images), size: size)
            await settle(host)
            session.input.active = true
            session.input.prefersLook = false
            viewport.updateGizmo(camera: camera)
            if index == 1 { viewport.gizmo.selectAxis(.y) }
            await settle(host)
            let metalSnapshots = try await captureMetalViews(in: host, session: session)
            try snapshot(host, name: name, scale: 2)
            for view in metalSnapshots { view.removeFromSuperview() }
            closeHosts()
        }
        try JSONSerialization.data(
            withJSONObject: [
                "size": [1440, 900], "scale": 2, "source": "Native Metal and workspace controls in a temporary Minecraft world",
            ],
            options: [.prettyPrinted, .sortedKeys]
        )
        .write(to: URL(fileURLWithPath: directory).appendingPathComponent("placement-capture.json"))
        await session.shutdown()
    }

    private func captureMetalViews(in host: NSView, session: DocumentSession) async throws -> [NSView] {
        let views = descendants(host)
        var snapshots: [NSView] = []
        func install(_ image: CGImage, in view: NSView) {
            let content = NSImageView(frame: view.bounds)
            content.image = NSImage(cgImage: image, size: view.bounds.size)
            content.imageScaling = .scaleAxesIndependently
            content.autoresizingMask = [.width, .height]
            content.wantsLayer = true
            content.layer?.zPosition = 1
            view.addSubview(content)
            content.displayIfNeeded()
            snapshots.append(content)
        }
        let mapRenderer = try MapMetalRenderer(device: XCTUnwrap(session.device))
        for map in views.compactMap({ $0 as? MapMetalView }) {
            await map.waitUntilIdle()
            guard let frame = map.displayedFrame else { continue }
            let region = session.maps.miniRegion(
                at: session.camera.position, projection: MapPresentation(frame).projection, size: map.bounds.size, frame: frame)
            let raster = try mapRenderer.snapshot(frame: frame, region: region, width: Int(map.bounds.width) * 2, height: Int(map.bounds.height) * 2)
            install(try XCTUnwrap(PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height)), in: map)
        }
        let canvases = descendants(host).compactMap { $0 as? SelectionModelCanvas }
        XCTAssertEqual(canvases.count, 1)
        for canvas in canvases {
            await canvas.rendering?.task.value
            let texture = try SceneCapture.texture(in: session, width: Int(canvas.bounds.width) * 2, height: Int(canvas.bounds.height) * 2)
            let projections = try XCTUnwrap(session.editing).projections
            let model = try XCTUnwrap(projections.model)
            let renderer = try XCTUnwrap(session.renderer)
            let ready = try await renderer.prepareModel(model)
            let aspect = Float(canvas.bounds.width / canvas.bounds.height)
            let frame = ModelFrame(
                texture: texture,
                eye: projections.orbit.eye(center: model.center, halfExtent: model.halfExtent, aspect: aspect, projectionTangent: CameraSnapshot.tangent),
                center: model.center, aspect: aspect, animatedTextures: false, time: 0,
                transparentBackground: canvas.transparentBackground)
            await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
                Task { await renderer.drawModel(frame, model: ready, completion: { done.resume() }) }
            }
            var pixels = [UInt8](repeating: 0, count: texture.width * texture.height * 4)
            texture.getBytes(&pixels, bytesPerRow: texture.width * 4, from: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0)
            XCTAssertTrue(stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 })
            install(try cgImage(pixels, width: texture.width, height: texture.height), in: canvas)
        }
        return snapshots
    }

    func testShortDataFormsFitTheirContentsAndKeepTheDraftAcrossFullHeightTabs() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let source = try Data(contentsOf: fixture.file)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        session.openDataEditor(tab: .properties)
        await editing.waitForDataChange()
        let history = await editing.document.history()
        let revision = await editing.document.revision
        let pending = "{id:'minecraft:chest',x:5,y:1,z:5,CustomChest:101L,Items:[]}"
        editing.objectModel.objectNBT = pending
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let host = host(WorkspaceView(session: session), size: size)
            var heights: [DataEditorTab: CGFloat] = [:]
            for tab in [DataEditorTab.properties, .inventory, .fields, .nbt, .properties] {
                session.updateDataContext(tab: tab)
                await settle(host)
                let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
                heights[tab] = panel.height
                XCTAssertLessThanOrEqual(panel.maxY, size.height - 7)
                if tab == .fields || tab == .nbt {
                    XCTAssertLessThanOrEqual(panel.maxY, size.height - 32)
                }
                let close = try target("Close data controls", in: host)
                let closeFrame = close.convert(close.bounds, to: host)
                XCTAssertTrue(panel.insetBy(dx: -0.5, dy: -0.5).contains(closeFrame), "\(tab.rawValue) · \(panel) · close \(closeFrame)")
                XCTAssertEqual(editing.objectModel.objectNBT, pending)
                try snapshot(host, name: "compact-data-\(tab.rawValue.lowercased())-\(Int(size.width))", scale: 1)
            }
            if size.height >= 800 {
                XCTAssertLessThan(try XCTUnwrap(heights[.properties]), try XCTUnwrap(heights[.fields]) - 20)
                XCTAssertLessThan(try XCTUnwrap(heights[.inventory]), try XCTUnwrap(heights[.nbt]) - 20)
            }
            XCTAssertEqual(try XCTUnwrap(heights[.fields]), try XCTUnwrap(heights[.nbt]), accuracy: 0.5)
            host.rootView = AnyView(EmptyView())
            await settle(host)
        }
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        let finalHistory = await editing.document.history()
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalHistory, history)
        XCTAssertEqual(finalRevision, revision)
        await session.shutdown()
    }

    func testFloatingPanelsMoveByTheirTitlesAndRecallTheirPositions() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()

        let host = NSHostingView(rootView: WorkspaceSceneControls(session: session, editing: editing))
        host.frame = CGRect(x: 0, y: 0, width: 960, height: 600)
        XCTAssertNil(host.window)
        let details = "overlay.selection.details"
        let context = "overlay.context"

        func panel(_ key: String, when ready: @escaping (CGRect) -> Bool = { _ in true }) async throws -> CGRect {
            await waitForLayout(host, when: { session.sceneOverlayFrames[key].map(ready) == true })
            return try XCTUnwrap(session.sceneOverlayFrames[key])
        }

        func drag(_ key: String, by delta: CGSize, beside button: String) async throws -> CGRect {
            let before = try await panel(key)
            let handle = try XCTUnwrap(descendants(host).compactMap { $0 as? WorkspacePanelDragHandle }.first)
            let center = CGPoint(x: handle.bounds.midX, y: handle.bounds.midY)
            XCTAssertTrue(handle.hitTest(handle.convert(center, to: handle.superview)) === handle)
            let point = handle.convert(center, to: nil)
            let control = try target(button, in: host)
            XCTAssertFalse(handle.convert(handle.bounds, to: host).intersects(control.convert(control.bounds, to: host)))
            let end = CGPoint(x: point.x + delta.width, y: point.y - delta.height)
            func event(_ type: NSEvent.EventType, _ location: CGPoint) throws -> NSEvent {
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: location, modifierFlags: [], timestamp: 0,
                        windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            }
            handle.mouseDown(with: try event(.leftMouseDown, point))
            handle.mouseDragged(with: try event(.leftMouseDragged, end))
            handle.mouseUp(with: try event(.leftMouseUp, end))
            return try await panel(key, when: { $0.origin != before.origin })
        }

        session.openSelectionInspector(.info)
        let initialDetails = try await panel(details)
        XCTAssertEqual(initialDetails.minX, 8, accuracy: 1)
        XCTAssertEqual(initialDetails.minY, 8, accuracy: 1)
        let actionFrames = try ["Read Wiki", "Properties…", "Close selection details · Esc"].map { title in
            let action = try target(title, in: host)
            return action.convert(action.bounds, to: host)
        }
        XCTAssertTrue(actionFrames.allSatisfy { abs($0.width - 28) <= 1 })
        XCTAssertLessThan(actionFrames[0].maxX, actionFrames[1].minX)
        XCTAssertLessThan(actionFrames[1].maxX, actionFrames[2].minX)
        let movedDetails = try await drag(details, by: CGSize(width: 96, height: 0), beside: "Properties…")
        XCTAssertEqual(movedDetails.minX, initialDetails.minX + 96, accuracy: 1)

        session.openDataEditor(tab: .properties)
        await editing.waitForDataChange()
        let initialData = try await panel(context)
        XCTAssertEqual(initialData.minX, 8, accuracy: 1)
        XCTAssertEqual(initialData.minY, 8, accuracy: 1)
        let movedData = try await drag(context, by: CGSize(width: 96, height: 16), beside: "Close data controls")
        XCTAssertEqual(movedData.minX, initialData.minX + 96, accuracy: 1)
        XCTAssertEqual(movedData.minY, initialData.minY + 16, accuracy: 1)
        let dataID = session.dataEditor?.id
        session.updateDataContext(tab: .nbt)
        let raw = try await panel(context, when: { $0.height > movedData.height })
        XCTAssertEqual(raw.origin, movedData.origin)
        XCTAssertEqual(session.dataEditor?.id, dataID)
        let atEdge = try await drag(context, by: CGSize(width: 4000, height: 4000), beside: "Close data controls")
        XCTAssertEqual(atEdge.maxX, host.bounds.width - 8, accuracy: 1)
        XCTAssertEqual(atEdge.maxY, host.bounds.height - 8, accuracy: 1)

        session.closeDataEditor()
        editing.choose(.init(x: 2, y: 0, z: 2), extending: false)
        await editing.waitForSelection()
        session.openSelectionInspector(.info)
        let nextDetails = try await panel(details)
        XCTAssertEqual(nextDetails.minX, movedDetails.minX, accuracy: 1)
        session.openDataEditor(tab: .nbt)
        let nextData = try await panel(context)
        XCTAssertEqual(nextData.origin, atEdge.origin)
        host.frame.size = CGSize(width: 700, height: 440)
        let resized = try await panel(context, when: { $0.maxX <= 693 && $0.maxY <= 433 })
        XCTAssertEqual(resized.maxX, 692, accuracy: 1)
        XCTAssertEqual(resized.maxY, 432, accuracy: 1)

        session.openTools(.diagnostics)
        let report = try await panel(context, when: { $0.minX < resized.minX })
        XCTAssertEqual(report.minX, 8, accuracy: 1)
        XCTAssertEqual(report.minY, 8, accuracy: 1)
        let movedReport = try await drag(context, by: CGSize(width: 60, height: 0), beside: "Close world diagnostics controls")
        XCTAssertEqual(movedReport.minX, report.minX + 60, accuracy: 1)
        session.openDataEditor(tab: .nbt)
        let returnedData = try await panel(context, when: { $0.origin == resized.origin })
        XCTAssertEqual(returnedData, resized)
        await session.shutdown()
    }

    func testHoverPortraitOnlyRepeatsWhenTheSelectedPreviewCannotRepresentItsTarget() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        session.hover(fixture.ray(1.8))
        await session.inspection.waitUntilIdle()
        let selected = try XCTUnwrap(session.inspection.entity)
        editing.select(selected)
        await editing.waitForSelection()
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        let inspector = TargetMiniInspector(session: session, inspection: session.inspection, preview: session.inspection.preview)
        XCTAssertNotNil(editing.projections.model)
        XCTAssertTrue(inspector.duplicatesSelectionPortrait)
        session.toggleSidePanels()
        XCTAssertFalse(inspector.duplicatesSelectionPortrait)
        session.toggleSidePanels()
        session.hover(fixture.ray(3.1))
        await session.inspection.waitUntilIdle()
        XCTAssertNotNil(session.inspection.entity)
        XCTAssertNotEqual(session.inspection.entity, selected)
        XCTAssertFalse(inspector.duplicatesSelectionPortrait)
        let ray = BlockRay(origin: .init(5.5, 5, 5.5), direction: .init(0, -1, 0))
        session.hover(ray)
        await session.inspection.waitUntilIdle()
        editing.choose(.init(x: 5, y: 1, z: 5), extending: false)
        await editing.waitForSelection()
        await editing.projections.waitUntilIdle()
        XCTAssertTrue(inspector.duplicatesSelectionPortrait)
        editing.choose(.init(x: 6, y: 1, z: 5), extending: true)
        await editing.waitForSelection()
        await editing.projections.waitUntilIdle()
        XCTAssertFalse(inspector.duplicatesSelectionPortrait)
        await session.shutdown()
    }

    func testSuppressedHoverPortraitKeepsTheTargetDetailsAndReleasesItsSpace() async throws {
        defer { closeHosts() }
        let size = CGSize(width: TargetMiniInspector.width, height: TargetMiniInspector.maximumHeight)
        let host = host(Color.clear, size: size)
        for shown in [true, false] {
            host.rootView = AnyView(
                TargetInspectorContent(
                    name: "Chest", image: nil, status: nil, facts: [.init(title: "Contents", text: "3 saved stacks")], materials: nil,
                    model: AnyView(TargetPictureProbe()), showsPortrait: shown
                ).hoverHints())
            await settle(host)
            let pictures = descendants(host).filter { $0.identifier?.rawValue == "target-picture-probe" }
            XCTAssertEqual(pictures.count, shown ? 1 : 0)
            XCTAssertTrue(try target("Chest", in: host).accessibilityHelp()?.contains("Read the complete target properties and details.") == true)
        }
    }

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

    func testHoverPictureStaysCenteredBelowItsCaptionWhenNamesAndPropertiesChange() async throws {
        defer { closeHosts() }
        let host = host(Color.clear, size: CGSize(width: TargetMiniInspector.width, height: TargetMiniInspector.maximumHeight))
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
            XCTAssertEqual(frame.size, CGSize(width: 80, height: 80))
            XCTAssertEqual(frame.midX, TargetMiniInspector.width / 2, accuracy: 0.5)
            let caption = try XCTUnwrap(
                descendants(host).compactMap { $0 as? HoverHintTarget }.first { $0.accessibilityHelp()?.hasPrefix(name + "\n") == true })
            let label = caption.convert(caption.bounds, to: host)
            XCTAssertEqual(label.midX, frame.midX, accuracy: 0.5)
            XCTAssertLessThanOrEqual(label.maxY + 4, frame.minY + 0.5)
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
                        for root in roots { await waitForLayout(root) }
                        let nativeHints = roots.flatMap(hints)
                        func nativeTarget(_ title: String) throws -> HoverHintTarget {
                            try XCTUnwrap(
                                nativeHints.first {
                                    $0.accessibilityHelp()?.hasPrefix(title + "\n") == true || $0.accessibilityHelp()?.hasPrefix(title + " · ") == true
                                },
                                title + "\nAvailable: "
                                    + nativeHints.compactMap { $0.accessibilityHelp()?.components(separatedBy: "\n").first }.joined(separator: ", "))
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
            let isolateHint = "Isolate\n" + DocumentSession.isolateSelectionDetail
            XCTAssertFalse(initial.contains { $0.accessibilityHelp()?.hasPrefix(isolateHint) == true })
            let canvas = try XCTUnwrap(descendants(host).compactMap { $0 as? SelectionModelCanvas }.first)
            let model = canvas.convert(canvas.bounds, to: host)
            let reset = try target("Reset view", in: host)
            let pause = try target("Pause preview rotation", in: host)
            let details = try ["Original textures", "About this selection"].map { try target($0, in: host) }
            let resetFrame = reset.convert(reset.bounds, to: host)
            for control in [reset, pause] + details {
                let frame = control.convert(control.bounds, to: host)
                XCTAssertTrue(model.contains(frame), "\(control.accessibilityHelp() ?? "Control") · \(frame) outside \(model) at \(size)")
                XCTAssertEqual(control.bounds.size, CGSize(width: 28, height: 28))
            }
            let detailFrames = details.map { $0.convert($0.bounds, to: host) }
            XCTAssertEqual(Set(detailFrames.map(\.minY)).count, 1)
            for (first, second) in zip(detailFrames, detailFrames.dropFirst()) { XCTAssertEqual(first.maxX + 4, second.minX, accuracy: 0.5) }
            XCTAssertEqual(detailFrames[0].minY, resetFrame.minY, accuracy: 0.5)
            let fixedModel = try XCTUnwrap(
                session.sceneOverlayFrames["overlay.selection.model"], session.sceneOverlayFrames.keys.sorted().joined(separator: ", "))
            XCTAssertEqual(fixedModel.minY, 8, accuracy: 0.5)
            XCTAssertEqual(fixedModel.maxX, session.sceneViewportSize.width - 16 - WorkspaceSelectionLayout.hudWidth, accuracy: 0.5)
            let identity = try XCTUnwrap(descendants(host).compactMap { $0 as? InstanceIdentityControl }.first)
            let identityFrame = identity.convert(identity.bounds, to: host)
            XCTAssertTrue(fixedModel.contains(identityFrame))
            XCTAssertEqual(identityFrame.minX, fixedModel.minX + 8, accuracy: 0.5)
            XCTAssertEqual(identityFrame.maxY, fixedModel.maxY - 8, accuracy: 0.5)
            for position in [SIMD3<Double>(1, 2, 3), SIMD3(-12345.6, 123.4, -98765.4), SIMD3(12345678.9, -123.4, 9876543.2)] {
                session.camera.position = position
                await settle(host)
                XCTAssertEqual(session.sceneOverlayFrames["overlay.selection.model"], fixedModel)
            }
            for title in ["Isolate", "Jigsaw", "Document details", "Frame rate · FPS"] {
                let control = try target(title, in: host)
                let chrome = try XCTUnwrap(host.window?.contentView?.superview)
                if control.window === host.window {
                    let frame = control.convert(control.bounds, to: chrome)
                    XCTAssertTrue(chrome.bounds.contains(frame))
                    XCTAssertFalse(frame.intersects(host.convert(model, to: chrome)))
                } else {
                    XCTAssertNotNil(
                        host.window?.toolbar?.items.first { item in item.view.map { control.isDescendant(of: $0) } == true }?.menuFormRepresentation)
                }
            }
            try snapshot(host, name: "select-preview-\(Int(size.width))-closed", scale: 1)
            session.toolControlsShown = true
            session.toggleSelectionActions()
            await settle(host)
            let options = hints(host)
            let menu = SelectionActionMenu.make(in: session, context: try XCTUnwrap(session.currentSelectionActions))
            XCTAssertEqual(menu.items.filter { $0.identifier?.rawValue == "isolate" }.count, 1)
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.hasPrefix(isolateHint) == true })
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.hasPrefix("Corner ") == true })
            XCTAssertFalse(options.contains { $0.accessibilityHelp()?.contains("90° around") == true })
            XCTAssertEqual(descendants(host).compactMap { $0 as? SelectionCornerLabels }.count, 1)
            XCTAssertEqual(descendants(host).compactMap { $0 as? PlacementGizmo }.count, 1)
            let identities = options.filter { $0.accessibilityHelp()?.hasPrefix("Selected region · ") == true }
            XCTAssertEqual(identities.count, 1)
            let caption = try XCTUnwrap(identities.first)
            XCTAssertTrue(fixedModel.insetBy(dx: -0.5, dy: -0.5).contains(caption.convert(caption.bounds, to: host)))
            XCTAssertEqual(options.filter { $0.accessibilityHelp()?.hasPrefix("Reset view\n") == true }.count, 1)
            XCTAssertEqual(options.filter { $0.accessibilityHelp()?.hasPrefix("About this selection\n") == true }.count, 1)
            try snapshot(host, name: "select-preview-\(Int(size.width))-options", scale: 2)
            session.openSelectionInspector(.info)
            await settle(host)
            XCTAssertEqual(session.selectionInspectorPage, .info)
            XCTAssertTrue(session.toolControlsShown)
            let detailsFrame = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection.details"])
            session.toggleLook()
            await settle(host)
            XCTAssertTrue(session.isFlying)
            XCTAssertEqual(session.sceneOverlayFrames["overlay.selection.details"], detailsFrame)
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

    func testFlyAndTabKeepTheCurrentPaintPreviewButAnotherToolCancelsIt() async throws {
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
        XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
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
        let paintContext = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
        for _ in 0..<2 {
            session.chooseFly()
            await settle(host)
            XCTAssertTrue(session.isFlying)
            XCTAssertEqual(session.sceneOverlayFrames["overlay.context"], paintContext)
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close paint controls\n") == true })
            XCTAssertTrue(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
            session.choosePointerTool(.paint)
            await settle(host)
            XCTAssertFalse(session.isFlying)
            XCTAssertEqual(editing.preview?.placement?.origin, placement.origin)
            XCTAssertEqual(editing.preview?.placement?.clipboard.indices, placement.clipboard.indices)
            XCTAssertEqual(editing.preview?.placement?.clipboard.palette, placement.clipboard.palette)
            XCTAssertEqual(editing.selection, selection)
            XCTAssertEqual(session.selectedPointerTool, .paint)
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
        session.chooseFly()
        session.choosePointerTool(.select)
        await settle(host)
        XCTAssertFalse(session.isFlying)
        XCTAssertEqual(session.selectedPointerTool, .select)
        XCTAssertNil(editing.preview)
        XCTAssertFalse(editing.isStamping)
        XCTAssertEqual(editing.paintClipboard?.indices, fixture.value.indices)
        XCTAssertEqual(session.cameraPresentation, camera)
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
            let sceneSize = CGSize(width: size.width - session.preferences.sidebarWidth - 1, height: size.height)
            session.sceneViewportSize = sceneSize
            for mode in ["Select", "Paint", "Terrain"] {
                if mode == "Select" {
                    session.choosePointerTool(.select)
                    let cow = try XCTUnwrap(WorldEntity.read(.list(type: 10, scene.entities ?? [])).first)
                    editing.select(cow)
                    await editing.waitForSelection()
                } else {
                    session.choosePointerTool(mode == "Terrain" ? .terrain : .paint)
                }
                let viewport = MetalViewport(session: session)
                viewport.frame = CGRect(origin: .zero, size: sceneSize)
                let texture = try SceneCapture.texture(in: session, width: Int(sceneSize.width) * 2, height: Int(sceneSize.height) * 2)
                let camera = CameraSnapshot(
                    position: session.camera.position, forward: session.camera.forward, aspect: Float(sceneSize.width / sceneSize.height), inputAt: nil)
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
                XCTAssertEqual(frame.visibleArea, SIMD4<Int>(0, 0, Int(sceneSize.width) * 2, Int(sceneSize.height) * 2))
                let background = try cgImage(pixels, width: texture.width, height: texture.height)
                if mode == "Paint", size.width == 1040 { try rawSnapshot(background) }
                let host = host(
                    CapturedWorkspaceControls(session: session, editing: editing, background: background).environment(\.actionIconImages, images), size: size)
                await settle(host)
                if mode == "Select" {
                    XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
                    session.toggleSelectionActions()
                    await settle(host)
                    try verifySelectionMenu(in: session)
                    session.closeSelectionActions()
                    await settle(host)
                    XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Close selection controls\n") == true })
                    session.choosePointerTool(.select)
                    session.toggleSelectionActions()
                    await settle(host)
                    try verifySelectionMenu(in: session)
                    session.toggleSidePanels()
                    await settle(host)
                    session.toggleSidePanels()
                    await settle(host)
                    try verifySelectionMenu(in: session)
                    session.closeSelectionActions()
                    await settle(host)
                }
                XCTAssertEqual(session.cameraPresentation, capturedCamera)
                let targets = hints(host)
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Issues · 1 error, 0 warnings\n") == true })
                for name in ["Fly · Tab", "Select", "Paint", "Erase", "Terrain", "Search", "Wiki"] {
                    let control = try target(name, in: host)
                    XCTAssertEqual(control.bounds.size, CGSize(width: 28, height: 28), name)
                }
                XCTAssertNil(session.sceneOverlayFrames["overlay.tools"], "The toolbar is outside the scene")
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Cursor · Tab\n") == true })
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Individual\n") == true })
                XCTAssertFalse(targets.contains { $0.accessibilityHelp()?.hasPrefix("Structure\n") == true })
                XCTAssertEqual(session.scenePanelWidth, 0)
                XCTAssertEqual(session.preferences.sidebarWidth, 320)
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Apply · Return") == true })
                XCTAssertTrue(targets.contains { $0.accessibilityHelp()?.hasPrefix("Cancel preview · Esc\n") == true })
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
                    let cells = targets.filter { abs($0.bounds.width - 72) < 0.5 && abs($0.bounds.height - 80) < 0.5 }
                    let whole = cells.filter { $0.visibleRect.width >= 71.5 && $0.visibleRect.height >= 79.5 }
                    XCTAssertGreaterThanOrEqual(whole.count, 8, "Paint must show at least two complete rows without shrinking the cards")
                    let material = try target("Paint material", in: host)
                    let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
                    XCTAssertTrue(panel.contains(material.convert(material.bounds, to: host)))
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

    func testSelectionDetailsAreCenteredCompactAndIndependentFromToolControls() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.select)
        editing.select(BlockSelection(.zero, .init(x: 3, y: 1, z: 3)))
        await editing.waitForSelection()
        editing.projections.shown = true
        await editing.projections.waitUntilIdle()
        let source = try Data(contentsOf: fixture.file)
        let revision = await editing.document.revision
        let selection = editing.selection
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1280, height: 800), CGSize(width: 1440, height: 900)] {
            session.closeSelectionInspector()
            session.choosePointerTool(.select)
            let host = host(WorkspaceView(session: session), size: size)
            await settle(host)
            let camera = session.cameraPresentation
            XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
            for page in [InspectorPage.textures, .info] {
                session.openSelectionInspector(page)
                await settle(host)
                await editing.waitForDataChange()
                await settle(host)
                let details = try XCTUnwrap(session.sceneOverlayFrames["overlay.selection.details"])
                XCTAssertEqual(details.midX, session.sceneViewportSize.width / 2, accuracy: 1)
                XCTAssertEqual(details.midY, session.sceneViewportSize.height / 2, accuracy: 1)
                XCTAssertLessThanOrEqual(details.height, size.height - 16 + 1)
                XCTAssertEqual(details.width, min(page == .info ? 640 : 800, session.sceneViewportSize.width - 16), accuracy: 1)
                XCTAssertGreaterThanOrEqual(details.minX, 8 - 1)
                XCTAssertLessThanOrEqual(details.maxX, session.sceneViewportSize.width - 8 + 1)
                XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
                if page == .info {
                    try verifyControlHit("Properties…", in: host, session: session)
                    XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Analyze selection\n") == true })
                    if size.height >= 800 {
                        let lastDetail = try target("Light proximity", in: host)
                        XCTAssertEqual(lastDetail.visibleRect.height, lastDetail.bounds.height, accuracy: 0.5)
                        XCTAssertTrue(details.contains(lastDetail.convert(lastDetail.bounds, to: host)))
                    }
                }
                let close = try target("Close selection details · Esc", in: host)
                let closeFrame = close.convert(close.bounds, to: host)
                XCTAssertEqual(closeFrame.minY, details.minY + 8, accuracy: 1)
                XCTAssertEqual(closeFrame.maxX, details.maxX - 8, accuracy: 1)
                try verifyControlHit("Close selection details · Esc", in: host, session: session)
                let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
                let padding = CGPoint(x: details.minX + 3, y: details.minY + 3)
                let hit = host.hitTest(host.convert(padding, to: host.superview))
                XCTAssertFalse(hit === viewport || hit?.isDescendant(of: viewport) == true)
                XCTAssertFalse(viewport.pointsAtScene(host.convert(padding, to: nil)))
                XCTAssertEqual(session.selectedPointerTool, .select)
                for scale in [1, 2] { try snapshot(host, name: "selection-details-\(page)-\(Int(size.width))-\(scale)x", scale: scale) }
            }
            session.closeToolControls()
            XCTAssertEqual(session.selectionInspectorPage, .info)
            session.escapeWorkspace()
            await settle(host)
            XCTAssertEqual(session.selectionInspectorPage, .model)
            XCTAssertFalse(session.toolControlsShown)
            XCTAssertNil(session.sceneOverlayFrames["overlay.selection.details"])
            XCTAssertEqual(editing.selection, selection)
            XCTAssertEqual(session.cameraPresentation, camera)
            host.rootView = AnyView(EmptyView())
        }
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, revision)
        XCTAssertEqual(try Data(contentsOf: fixture.file), source)
        await session.shutdown()
    }

    func testFallbackToolbarKeepsOneRowAndOpensTheContextBelowPaint() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let names = ["Fly · Tab", "Select", "Paint", "Erase", "Terrain", "Search", "Wiki", "Structure bounds", "History", "Files"]
        for size in [CGSize(width: 1040, height: 480), CGSize(width: 1440, height: 900)] {
            let host = host(WorkspaceSceneControls(session: session, editing: editing), size: size)
            await settle(host)
            let context = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
            let row = try XCTUnwrap(session.sceneOverlayFrames["overlay.tools"])
            XCTAssertGreaterThan(context.minY, row.maxY)
            var previous: CGRect?
            for name in names {
                let control = try target(name, in: host)
                let rect = control.convert(control.bounds, to: host)
                XCTAssertEqual(rect.size, CGSize(width: 28, height: 28), name)
                XCTAssertTrue(row.contains(rect), name)
                XCTAssertTrue(host.bounds.contains(rect), name)
                XCTAssertEqual(control.visibleRect.size, control.bounds.size, name)
                if name == "Paint" { XCTAssertEqual(rect.minX, context.minX, accuracy: 0.5) }
                if let previous {
                    XCTAssertEqual(rect.midY, previous.midY, accuracy: 0.5, name)
                    XCTAssertEqual(rect.minX - previous.maxX, name == "Search" ? 8 : Appearance.grid, accuracy: 0.5, name)
                }
                previous = rect
            }
            host.rootView = AnyView(EmptyView())
        }
        await session.shutdown()
    }

    func testNativeToolbarAnchorsSearchAndKeepsTheOverflowCommand() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.choosePointerTool(.select)
        let host = host(WorkspaceView(session: session), size: CGSize(width: 1440, height: 480))
        let window = try XCTUnwrap(host.window)
        for width in [CGFloat(1440), Appearance.minimumWorkspaceWidth, 700] {
            let size = CGSize(width: width, height: 480)
            hostSizes[ObjectIdentifier(host)] = size
            window.setContentSize(size)
            await settle(host)
            let toolbar = try XCTUnwrap(window.toolbar)
            let sections = try XCTUnwrap(toolbar.items.first { $0.itemIdentifier.rawValue == "sections" })
            let isVisible = toolbar.visibleItems?.contains(where: { $0.itemIdentifier == sections.itemIdentifier }) == true
            let anchors = try XCTUnwrap(session.nativeToolAnchors)
            if width == 1440 { XCTAssertTrue(isVisible) }
            if width == 700 { XCTAssertFalse(isVisible) }
            if isVisible {
                let button = try target("Search", in: host)
                let buttonFrame = button.convert(button.bounds, to: host)
                XCTAssertFalse(buttonFrame.intersects(host.bounds))
                XCTAssertEqual(try XCTUnwrap(anchors["anchor.Search"]), buttonFrame.minX, accuracy: 1)
            } else {
                XCTAssertNil(anchors["anchor.Search"], "A hidden button cannot anchor an open form")
            }
            if width == 1440 {
                WorkspaceToolCommand.search.perform(in: session)
                await settle(host)
            }
            XCTAssertEqual(session.toolWorkspace, .search)
            XCTAssertTrue(WorkspaceToolCommand.search.selected(in: session))
            XCTAssertFalse(WorkspaceToolCommand.pointer(.select).selected(in: session))
            let context = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
            let anchorX = try XCTUnwrap(anchors[isVisible ? "anchor.Search" : "toolbar"])
            let expectedX = WorkspaceToolDock.panelX(anchorX: anchorX, width: context.width, availableWidth: session.sceneViewportSize.width)
            XCTAssertEqual(context.minX, expectedX, accuracy: 1)
            XCTAssertEqual(context.minY, 8, accuracy: 0.5)
            XCTAssertNil(session.sceneOverlayFrames["overlay.tools"])
            if !isVisible {
                session.escapeWorkspace()
                await settle(host)
                XCTAssertNil(session.toolWorkspace)
                XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
                let menu = try XCTUnwrap(sections.menuFormRepresentation?.submenu)
                let search = try XCTUnwrap(menu.item(withTitle: "Search"))
                menu.performActionForItem(at: menu.index(of: search))
                await settle(host)
                XCTAssertEqual(session.toolWorkspace, .search)
                XCTAssertEqual(session.sceneOverlayFrames["overlay.context"], context)
            }
        }
        session.escapeWorkspace()
        await settle(host)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
        await session.shutdown()
    }

    func testChoosingPaintBlockCardClosesControlsAndReopensWithItsMaterial() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let identifier = "minecraft:oak_log"
        XCTAssertNotEqual(editing.materialModel.blockIdentifier, identifier)
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        session.preparePaletteBrowsers()
        let browser = try XCTUnwrap(session.paletteBrowsers[.blocks])
        browser.search = identifier
        let host = host(WorkspaceView(session: session), size: CGSize(width: 1040, height: 600))
        await waitForLayout(
            host,
            when: {
                browser.isCurrent && browser.content?.choices.first?.identifier == identifier
                    && session.sceneOverlayFrames["overlay.context"] != nil
                    && self.hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Oak Log\n") == true }
            })

        let card = try target("Oak Log", in: host)
        let point = card.convert(CGPoint(x: card.bounds.midX, y: card.bounds.midY), to: nil)
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        XCTAssertTrue(session.toolControlsShown)
        XCTAssertFalse(viewport.pointsAtScene(point))

        let input = try XCTUnwrap(descendants(host).compactMap { $0 as? ResourceBrowserKeyView }.first)
        let initialChoice = session.palettePlacement.generation
        for (text, code) in [("\u{f701}", UInt16(125)), ("\r", 36)] {
            let event = try XCTUnwrap(
                NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: 0, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code))
            XCTAssertTrue(try XCTUnwrap(input.handle)(event), "The mounted catalog did not handle key \(code)")
            await waitForLayout(host)
        }
        XCTAssertGreaterThan(session.palettePlacement.generation, initialChoice)

        await session.palettePlacement.wait()
        await waitForLayout(host, when: { !session.sceneOverlayFrames.keys.contains { $0.hasPrefix("overlay.context") } })
        XCTAssertEqual(editing.materialModel.blockIdentifier, identifier)
        XCTAssertEqual(session.selectedPointerTool, .paint)
        XCTAssertTrue(session.paintCatalogShown)
        XCTAssertFalse(session.toolControlsShown)
        XCTAssertTrue(viewport.pointsAtScene(point))

        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        await waitForLayout(host, when: { session.sceneOverlayFrames["overlay.context.catalog"] != nil })
        XCTAssertTrue(session.toolControlsShown)
        XCTAssertEqual(browser.search, identifier)
        XCTAssertEqual(try target("Paint material", in: host).accessibilityHelp(), "Paint material\n" + identifier)
        await session.shutdown()
    }

    func testPaintSearchReturnClosesControlsForReadyAndPendingResults() async throws {
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        session.preparePaletteBrowsers()
        let browser = try XCTUnwrap(session.paletteBrowsers[.blocks])
        browser.search = "minecraft:oak_log"
        let keyboard = CatalogKeyboardHost(
            WorkspaceView(session: session).font(Appearance.body).foregroundStyle(Appearance.ink).buttonStyle(PixelButtonStyle()).hoverHints(),
            size: CGSize(width: 1040, height: 600))
        defer { keyboard.close() }
        let host = keyboard.root
        await waitForLayout(host, when: { browser.isCurrent && browser.content?.choices.first?.identifier == "minecraft:oak_log" })
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)

        for (identifier, pending) in [("minecraft:oak_log", false), ("minecraft:birch_log", true)] {
            let search = try target("Search resources", in: host)
            let rect = search.convert(search.bounds, to: host)
            let point = host.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
            let field = try XCTUnwrap(
                descendants(host).compactMap { $0 as? NSTextField }.first {
                    $0.isEditable && rect.intersects($0.convert($0.bounds, to: host))
                })
            XCTAssertTrue(keyboard.window.makeFirstResponder(field))
            field.selectText(nil)
            await waitForLayout(host, when: { field.currentEditor() != nil })
            let generation = session.palettePlacement.generation
            if pending {
                browser.search = identifier
                XCTAssertFalse(browser.isCurrent)
            } else {
                XCTAssertTrue(browser.isCurrent)
            }
            try keyboard.key("\r", code: 36)
            if pending {
                XCTAssertEqual(session.palettePlacement.generation, generation)
                XCTAssertTrue(session.toolControlsShown)
            }
            await waitForLayout(
                host,
                when: {
                    editing.materialModel.blockIdentifier == identifier && !session.toolControlsShown
                        && !session.sceneOverlayFrames.keys.contains { $0.hasPrefix("overlay.context") }
                })
            XCTAssertGreaterThan(session.palettePlacement.generation, generation)
            XCTAssertEqual(session.selectedPointerTool, .paint)
            XCTAssertTrue(viewport.pointsAtScene(point))
            WorkspaceToolCommand.pointer(.paint).perform(in: session)
            await waitForLayout(host, when: { session.sceneOverlayFrames["overlay.context.catalog"] != nil })
            XCTAssertEqual(browser.search, identifier)
        }
        await session.shutdown()
    }

    func testPaintSettingsStayInsideOnePanelAndRepeatedToolbarClickHidesIt() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        session.choosePointerTool(.paint)
        let host = host(WorkspaceSceneControls(session: session, editing: editing), size: CGSize(width: 1040, height: 650))
        await settle(host)
        let initial = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
        let material = try target("Paint material", in: host)
        XCTAssertTrue(initial.contains(material.convert(material.bounds, to: host)))
        let operation = try XCTUnwrap(descendants(host).compactMap { $0 as? NSPopUpButton }.first { $0.itemTitles == ["Place", "Replace"] })
        let operationFrame = operation.convert(operation.bounds, to: host)
        let catalogFrame = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        let brushSize = try target("Brush size", in: host)
        for (title, places) in [("Replace", false), ("Place", true)] {
            operation.selectItem(withTitle: title)
            XCTAssertTrue(operation.sendAction(operation.action, to: operation.target))
            await settle(host)
            XCTAssertEqual(editing.brushModel.placeBlocks, places)
            XCTAssertEqual(operation.titleOfSelectedItem, title)
            XCTAssertEqual(operation.convert(operation.bounds, to: host), operationFrame)
            XCTAssertGreaterThanOrEqual(operation.bounds.width + 0.5, try XCTUnwrap(operation.cell).cellSize.width)
            for prefix in ["Paint operation", "Brush size", "Paint material and conditions"] {
                let control = try target(prefix, in: host)
                XCTAssertTrue(initial.insetBy(dx: 7, dy: 7).contains(control.convert(control.bounds, to: host)), prefix)
            }
            XCTAssertEqual(operation.convert(operation.bounds, to: host).midY, brushSize.convert(brushSize.bounds, to: host).midY, accuracy: 0.5)
            XCTAssertEqual(session.sceneOverlayFrames["overlay.context"], initial)
            XCTAssertEqual(session.sceneOverlayFrames["overlay.context.catalog"], catalogFrame)
            let search = try target("Search resources", in: host)
            XCTAssertFalse(search.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(catalogFrame.contains(search.convert(search.bounds, to: host)))
            try snapshot(host, name: "paint-operation-" + title.lowercased() + "-1x", scale: 1)
        }
        let browser = try XCTUnwrap(session.paletteBrowsers[.blocks])
        await waitForLayout(host, when: { browser.isCurrent })
        browser.turnPage(1)
        await waitForLayout(host, when: { browser.isCurrent && (browser.content?.offset ?? 0) > 0 })
        let page = try XCTUnwrap(browser.content)
        XCTAssertGreaterThan(page.offset, 0)
        let settings = try target("Paint material and conditions", in: host)
        XCTAssertGreaterThanOrEqual(settings.convert(settings.bounds, to: host).minY, initial.minY + 8)
        session.inspectorBrushSettingsShown = true
        await settle(host)
        let expanded = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
        XCTAssertEqual(browser.content?.offset, page.offset)
        XCTAssertEqual(browser.content?.choices.first?.identifier, page.choices.first?.identifier)
        XCTAssertEqual(session.sceneOverlayFrames["overlay.context.catalog"]?.origin, catalogFrame.origin)
        for title in ["Brush shape", "Build plane Y", "Paint material and conditions"] {
            let control = try target(title, in: host)
            XCTAssertTrue(expanded.insetBy(dx: 7, dy: 7).contains(control.convert(control.bounds, to: host)), title)
        }
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        await settle(host)
        XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
        XCTAssertEqual(session.selectedPointerTool, .paint)
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        await settle(host)
        XCTAssertEqual(session.sceneOverlayFrames["overlay.context"], expanded)
        XCTAssertNil(session.sceneOverlayFrames["overlay.actions"])
        XCTAssertTrue(session.inspectorBrushSettingsShown)
        session.inspectorBrushSettingsShown = false
        session.choosePaletteTab(.items)
        await settle(host)
        let catalog = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
        let choices: [(ScenePaletteTab, String, String, String)] = [
            (.items, "minecraft:experience_bottle", "Experience Bottle", "bottle"), (.entities, "minecraft:pig", "Pig", "pig"),
            (.effects, "minecraft:lightning_bolt", "Lightning Bolt", "lightning"),
        ]
        for (tab, identifier, name, query) in choices {
            session.choosePaletteTab(tab)
            let browser = try XCTUnwrap(session.paletteBrowsers[tab])
            browser.search = query
            session.choosePalette(identifier, kind: tab.kind)
            await session.palettePlacement.wait()
            await settle(host)
            XCTAssertTrue(editing.isStamping)
            XCTAssertEqual(editing.placementName, name)
            let current = try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"])
            XCTAssertEqual(current.minY, catalog.minY, accuracy: 0.5)
            XCTAssertEqual(current.height, catalog.height, accuracy: 0.5)
            XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
            XCTAssertFalse(WorkspaceSelectionOverlay.hasSelection(in: session, editing: editing))
            for prefix in ["Placement destination", "Copy spacing", "Current paste options", "Follow cursor", "Place blocks", "Place entities"] {
                XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix(prefix) == true }, prefix)
            }
            XCTAssertFalse(hints(host).contains { $0.accessibilityHelp()?.hasPrefix("Paste options\n") == true })
        }
        for (tab, _, _, query) in choices {
            session.choosePaletteTab(tab)
            XCTAssertEqual(session.paletteBrowsers[tab]?.search, query)
        }
        let blocks = BlockClipboard(dataVersion: 3955, size: SIMD3(2, 1, 1), palette: [.air], indices: [0, 0], objects: [])
        try session.placeCopy(blocks, blocks: true, creatures: true)
        await settle(host)
        XCTAssertNil(session.sceneOverlayFrames["overlay.context.catalog"])
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        await settle(host)
        XCTAssertEqual(try XCTUnwrap(session.sceneOverlayFrames["overlay.context.catalog"]).minY, catalog.minY, accuracy: 0.5)
        XCTAssertEqual(try target("Paste options", in: host).bounds.size, CGSize(width: 28, height: 28))
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection.model"])
        let history = await editing.document.history()
        XCTAssertTrue(history.entries.isEmpty)
        await session.shutdown()
    }

    func testToolButtonsDismissTheirPanelsWithoutReopeningTerrain() async throws {
        defer { closeHosts() }
        let fixture = try EditorFeedbackFixture()
        defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let editing = try XCTUnwrap(session.editing)
        let host = host(WorkspaceSceneControls(session: session, editing: editing), size: CGSize(width: 1040, height: 650))
        for tool in [PointerTool.erase, .terrain] {
            let command = WorkspaceToolCommand.pointer(tool)
            command.perform(in: session)
            await settle(host)
            XCTAssertNotNil(session.sceneOverlayFrames["overlay.context"])
            command.perform(in: session)
            await settle(host)
            XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
            XCTAssertEqual(session.selectedPointerTool, tool)
            command.perform(in: session)
            await settle(host)
            XCTAssertNotNil(session.sceneOverlayFrames["overlay.context"])
        }
        WorkspaceToolCommand.wiki.perform(in: session)
        await settle(host)
        XCTAssertEqual(session.toolWorkspace, .wiki)
        XCTAssertNotNil(session.sceneOverlayFrames["overlay.context"])
        WorkspaceToolCommand.wiki.perform(in: session)
        await settle(host)
        XCTAssertNil(session.toolWorkspace)
        XCTAssertEqual(session.selectedPointerTool, .terrain)
        XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
        await session.shutdown()
    }

    func testTransparentGapsReachTheViewportAndClosingDataDiscardsPendingInput() async throws {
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
        XCTAssertNil(session.sceneOverlayFrames["overlay.context"])
        let viewport = try XCTUnwrap(descendants(host).compactMap { $0 as? MetalViewport }.first)
        WorkspaceToolCommand.pointer(.paint).perform(in: session)
        await settle(host)
        let panel = try XCTUnwrap(session.sceneOverlayFrames["overlay.context"])
        for point in [CGPoint(x: panel.minX - 4, y: panel.midY), CGPoint(x: panel.maxX + 4, y: panel.midY)] {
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
        let revision = await editing.document.revision
        let pending = "{id:'minecraft:chest',CustomChest:101L,Items:[]}"
        editing.objectModel.objectNBT = pending
        try snapshot(host, name: "tool-dock-1040x650-data-1x", scale: 1)
        try verifyControlHit("Close data controls", in: host, session: session)
        session.closeToolControls()
        await settle(host)
        XCTAssertNil(session.dataEditor)
        XCTAssertTrue(editing.objectModel.objectNBT.isEmpty)
        let finalRevision = await editing.document.revision
        XCTAssertEqual(finalRevision, revision)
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
        try assertFits(box, in: wide, session: session, left: options.maxX + 8, right: wide.width - layout.model.minX + 8)
        session.camera.position.x += 5
        session.frameSelection()
        session.sceneOverlayFrames["overlay.target"] = CGRect(x: 872, y: 180, width: TargetMiniInspector.width, height: 72)
        await session.waitForFraming()
        try assertFits(box, in: wide, session: session, left: options.maxX + 8, right: wide.width - layout.model.minX + 8)
        let beforeRemoval = session.cameraPresentation
        session.sceneOverlayFrames = overlays.filter { !$0.key.hasPrefix("overlay.selection.") }
        XCTAssertEqual(session.cameraPresentation, beforeRemoval)
        session.frameSelection()
        await session.waitForFraming()
        try assertFits(box, in: wide, session: session, left: options.maxX + 8)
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
        XCTAssertEqual(session.framingMessage, "Close tool controls or hide side panels to frame the selection.")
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
        session.choosePointerTool(.select)
        let size = CGSize(width: 1440, height: 650)
        session.sceneViewportSize = size
        let host = host(WorkspaceView(session: session), size: size)
        await settle(host)
        let before = session.cameraPresentation
        session.openSelectionInspector(.info)
        await settle(host)
        XCTAssertEqual(session.cameraPresentation, before)
        let contextFrames = session.sceneOverlayFrames.filter { $0.key == "overlay.context" || $0.key.hasPrefix("overlay.context.") }.map(\.value)
        XCTAssertTrue(contextFrames.isEmpty)
        let selection = session.sceneOverlayFrames.filter { $0.key == "overlay.selection.model" || $0.key.hasPrefix("overlay.selection.controls.") }
            .values.reduce(CGRect.null) { $0.union($1) }
        XCTAssertFalse(selection.isNull)
        session.frameSelection()
        await session.waitForFraming()
        XCTAssertNil(session.sceneOverlayFrames["overlay.tools"])
        let viewport = session.sceneViewportSize
        try assertFits(box, in: viewport, session: session, right: viewport.width - selection.minX + 8)
        XCTAssertEqual(session.scenePanelWidth, 0)
        session.openTools(.history)
        await settle(host)
        XCTAssertNotNil(session.sceneOverlayFrames["overlay.context"])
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

    private func assertFits(_ box: BlockSelection, in size: CGSize, session: DocumentSession, left: CGFloat = 0, right: CGFloat = 0) throws {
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

    private func host(_ content: some View, size: CGSize, titled: Bool = true) -> NSHostingView<AnyView> {
        let host = NSHostingView(
            rootView: AnyView(
                content.font(Appearance.body).foregroundStyle(Appearance.ink)
                    .preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).toggleStyle(PixelToggleStyle())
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
            (host.window?.contentView?.superview ?? host).layoutSubtreeIfNeeded()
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
        try XCTUnwrap(hints(host).first { $0.accessibilityHelp()?.hasPrefix(title + "\n") == true || $0.accessibilityHelp()?.hasPrefix(title + " · ") == true })
    }

    private func verifySelectionMenu(in session: DocumentSession) throws {
        let context = try XCTUnwrap(session.currentSelectionActions)
        let menu = SelectionActionMenu.make(in: session, context: context)
        let copy = try XCTUnwrap(menu.items.first { $0.identifier?.rawValue == "copy" })
        XCTAssertEqual(copy.title, "Copy")
        XCTAssertNotNil(copy.action)
        XCTAssertNotNil(copy.target)
        XCTAssertNil(session.sceneOverlayFrames["overlay.selection-actions.panel"])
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
