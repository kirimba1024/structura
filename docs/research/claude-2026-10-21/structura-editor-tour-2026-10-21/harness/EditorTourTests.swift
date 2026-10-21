import TestSupport
import Editing
import Inspection
import Analysis
import Voxel
import Meshing
import MapsCore
import WorldModel
import Assets
import Document
import Streaming
import Rendering
import PixelUI
import DataUI
import AppKit
import Metal
import SwiftUI
import XCTest
import simd
@testable import Shell

@MainActor final class EditorTourTests: XCTestCase {
    private var session: DocumentSession!
    private var host: NSHostingView<WorkspaceView>!
    private var size = CGSize(width: 1480,height: 800)
    private var scale = 2.0
    private var output: URL!
    private var log: [String] = []
    private var pointer: SIMD2<Double>?

    func testTour() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let script = environment["STRUCTURA_TOUR"] else { throw XCTSkip("Set STRUCTURA_TOUR to a tour script") }
        let data = try Data(contentsOf: URL(fileURLWithPath: script))
        let tour = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        output = URL(fileURLWithPath: try XCTUnwrap(tour["output"] as? String))
        try FileManager.default.createDirectory(at: output,withIntermediateDirectories: true)
        if let value = tour["size"] as? [Double] { size = CGSize(width: value[0],height: value[1]) }
        if let value = tour["scale"] as? Double { scale = value }
        let only = (tour["only"] as? [String]).map(Set.init)
        PixelUI.registerFonts()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tour-"+UUID().uuidString)
        try FileManager.default.createDirectory(at: root,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        session = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",root.path]))
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        let world = URL(fileURLWithPath: try XCTUnwrap(tour["world"] as? String))
        let started = Date()
        session.open(world,preparedMaterials: materials)
        await session.waitForOpening()
        XCTAssertNotNil(session.editing,session.details)
        note("opened in \(Int(Date().timeIntervalSince(started)*1000)) ms · \(session.status) · \(session.details)")
        mount()
        try await settle(800)
        for case let shot as [String: Any] in tour["shots"] as? [Any] ?? [] {
            let name = try XCTUnwrap(shot["name"] as? String)
            if let only,!only.contains(name) { continue }
            let begun = Date()
            for case let step as [String: Any] in shot["steps"] as? [Any] ?? [] {
                do { try await perform(step) } catch { note("\(name): step \(step["op"] ?? "?") failed: \(error)") }
            }
            try await settle((shot["settle"] as? Int) ?? 600)
            try await capture(name)
            let terrainStatus = await session.coordinator?.statistics()
            note("\(name): terrain \((terrainStatus?.loaded ?? 0)+(terrainStatus?.missing ?? 0))/\(terrainStatus?.requested ?? 0) · \(Int(Date().timeIntervalSince(begun)*1000)) ms · camera \(session.camera.position) yaw \(session.camera.yaw) pitch \(session.camera.pitch) · \(state())")
        }
        for issue in session.issues.issues { note("issue: \(issue.text)") }
        try log.joined(separator: "\n").write(to: output.appendingPathComponent("tour.log"),atomically: true,encoding: .utf8)
        await session.shutdown()
    }

    private func mount() {
        host = NSHostingView(rootView: WorkspaceView(session: session))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = NSRect(origin: .zero,size: size)
        host.layoutSubtreeIfNeeded()
    }

    private func note(_ text: String) { log.append(text); print("TOUR "+text) }

    private func state() -> String {
        guard let editing = session.editing else { return "no document" }
        var parts = ["tool \(editing.brushModel.pointerTool.rawValue)","status \(editing.statusModel.message)"]
        if let selection = editing.selection { parts.append("selection \(selection.lower)…\(selection.upper)") }
        if let entity = editing.selectedEntity { parts.append("entity \(entity.id)") }
        if editing.preview != nil { parts.append("preview \(editing.preview?.label ?? "")") }
        if !session.hoverLabel.isEmpty { parts.append("hover \(session.hoverLabel)") }
        return parts.joined(separator: " · ")
    }

    private func vector(_ value: Any?) throws -> SIMD3<Double> {
        let list = try XCTUnwrap(value as? [Double])
        return SIMD3(list[0],list[1],list[2])
    }

    private func block(_ value: Any?) throws -> BlockPosition {
        let v = try vector(value)
        return BlockPosition(x: Int(floor(v.x)),y: Int(floor(v.y)),z: Int(floor(v.z)))
    }

    private var viewport: MetalViewport? { find(MetalViewport.self,in: host).first }

    private func find<T: NSView>(_ type: T.Type,in view: NSView) -> [T] {
        var result: [T] = []
        for child in view.subviews {
            if let match = child as? T { result.append(match) }
            result += find(type,in: child)
        }
        return result
    }

    private func camera(for viewport: MetalViewport) -> CameraSnapshot {
        CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(max(1,viewport.bounds.width)/max(1,viewport.bounds.height)),inputAt: nil)
    }

    private func configured(_ base: BlockRay) -> BlockRay {
        var ray = base
        ray.placementLook = SIMD3<Double>(session.camera.forward)
        ray.terrain = session.editing?.usesTerrainBrush == true
        ray.terrainGuide = session.editing?.exportMaterials?.guide
        ray.visible = session.sceneFilter
        ray.skipsContainingSolid = true
        if let materials = session.editing?.exportMaterials {
            ray.isOpaqueVolume = { state in
                let block = RenderBlock(state: state,materials: materials)
                return block.kind == 0 && block.occlusion.allSatisfy { $0 == .full }
            }
        }
        if let mask = session.editing?.isolationMask,mask.entity != nil { ray.entityVisible = { mask.containsEntity($0) } }
        if let editing = session.editing,editing.brushModel.pointerTool != .select { ray.maximumDistance = Double(TerrainRange.blocks*2) }
        ray.additionalEntities = session.scenePlayer.entity.map { [$0] } ?? []
        ray.bounds = session.editing?.editingBounds
        if let shapes = session.entityShapes { ray.entityShape = { try await shapes.shape($0) } }
        return ray
    }

    private func ray(_ step: [String: Any]) throws -> BlockRay {
        let viewport = try XCTUnwrap(viewport)
        let snapshot = camera(for: viewport)
        if let target = step["toward"] {
            let point = try vector(target),direction = SIMD3<Float>(point-session.camera.position),depth = simd_dot(direction,snapshot.forward)
            let x = Double(simd_dot(direction,snapshot.right)/(depth*CameraSnapshot.tangent*snapshot.aspect)),y = Double(simd_dot(direction,snapshot.up)/(depth*CameraSnapshot.tangent))
            pointer = SIMD2((x+1)/2,1-(y+1)/2)
            return configured(snapshot.ray(x: x,y: y))
        }
        let at = try XCTUnwrap(step["at"] as? [Double])
        pointer = SIMD2(at[0],at[1])
        return configured(snapshot.ray(x: at[0]*2-1,y: (1-at[1])*2-1))
    }

    private func aim(from eye: SIMD3<Double>,to target: SIMD3<Double>) {
        let forward = simd_normalize(target-eye)
        session.camera.yaw = atan2(-forward.x,forward.z)*180/Double.pi
        session.camera.pitch = asin(-forward.y)*180/Double.pi
        session.moveCamera(to: eye)
    }

    private func perform(_ step: [String: Any]) async throws {
        let op = try XCTUnwrap(step["op"] as? String)
        let editing = try XCTUnwrap(session.editing)
        switch op {
        case "camera":
            if let yaw = step["yaw"] as? Double { session.camera.yaw = yaw }
            if let pitch = step["pitch"] as? Double { session.camera.pitch = pitch }
            if let position = step["pos"] { session.moveCamera(to: try vector(position)) }
            if let target = step["target"] { aim(from: try vector(step["eye"] ?? [session.camera.position.x,session.camera.position.y,session.camera.position.z]),to: try vector(target)) }
            try await terrain()
        case "fly": session.input.active = true; session.startLooking()
        case "cursor": session.input.active = true; session.startSelecting()
        case "hover":
            let ray = try ray(step)
            session.hover(ray); editing.trackPlacement(ray)
        case "pointer": pointer = (step["at"] as? [Double]).map { SIMD2($0[0],$0[1]) }
        case "selectPlayer": session.scenePlayer.selectDisplayed(editing: editing); await session.scenePlayer.waitUntilIdle()
        case "pick": session.pickTarget(try ray(step),extending: step["extend"] as? Bool ?? false)
        case "selectBox": editing.select(BlockSelection(try block(step["a"]),try block(step["b"])))
        case "selectBlock": editing.choose(try block(step["block"]),extending: false)
        case "selectEntityAt": editing.selectCreature(at: try block(step["block"]))
        case "tool": session.choosePointerTool(try XCTUnwrap(PointerTool(rawValue: try XCTUnwrap(step["name"] as? String))))
        case "material": editing.chooseMaterial(try XCTUnwrap(step["name"] as? String))
        case "brush":
            if let radius = step["radius"] as? Int { editing.brushModel.brushRadius = radius }
            if let shape = step["shape"] as? String { editing.brushModel.brushShape = try XCTUnwrap(BrushShape(rawValue: shape)) }
            if let place = step["place"] as? Bool { editing.brushModel.placeBlocks = place }
        case "immediate": editing.setApplyImmediately(step["value"] as? Bool ?? true)
        case "fill": if let name = step["material"] as? String { editing.chooseMaterial(name) }; editing.propose(erase: false)
        case "erasePreview": editing.propose(erase: true)
        case "replace":
            editing.materialModel.replaceIdentifier = try XCTUnwrap(step["from"] as? String)
            if let mode = step["match"] as? String { editing.materialModel.replaceMatch = try XCTUnwrap(ReplaceMatchMode(rawValue: mode)) }
            editing.chooseMaterial(try XCTUnwrap(step["to"] as? String))
            editing.propose(erase: false,replace: true)
        case "copy":
            let intent: CopyIntent = switch step["intent"] as? String ?? "copy" { case "move": .move; case "duplicate": .duplicate; case "stamp": .stamp; default: .copy }
            editing.copy(intent)
        case "paste": editing.paste()
        case "turn": editing.transform(mirror: step["mirror"] as? Bool ?? false,quarters: step["quarters"] as? Int ?? 1)
        case "apply": editing.apply()
        case "cancel": _ = session.cancelGhost()
        case "isolate": session.isolateSelection()
        case "world": session.showWorld()
        case "frame": session.frameSelection(); await session.waitForFraming()
        case "search":
            session.openSearch()
            let search = editing.search
            if let kind = step["kind"] as? String { search.kind = try XCTUnwrap(ObjectSearchKind(rawValue: kind)) }
            search.text = step["text"] as? String ?? ""
            if let scope = step["scope"] as? String { search.scope = try XCTUnwrap(ObjectSearchScope(rawValue: scope)) }
            search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position,playersWorld: session.players.world,dimension: session.dimensionID,documentRevision: editing.documentRevision)
            await search.waitUntilIdle()
            if let index = step["choose"] as? Int,index < search.rows.count { search.chosen = search.rows[search.rows.startIndex+index] }
        case "map":
            if let name = step["projection"] as? String { session.openMap(try XCTUnwrap(MapProjection(rawValue: name))) }
            else { session.toggleMap() }
        case "panels": session.toggleSidePanels()
        case "lighting": session.lightingShown = step["shown"] as? Bool ?? true
        case "view":
            var current = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(session.viewOptions)) as? [String: Any])
            for (key,value) in try XCTUnwrap(step["set"] as? [String: Any]) { current[key] = value is NSNull ? nil : value }
            session.viewOptions = try JSONDecoder().decode(ViewOptions.self,from: JSONSerialization.data(withJSONObject: current))
        case "clip": session.clipMode = try XCTUnwrap(ClipMode(rawValue: try XCTUnwrap(step["mode"] as? String)))
        case "data":
            let tab = try XCTUnwrap(DataEditorTab(rawValue: step["tab"] as? String ?? "Properties"))
            session.openDataEditor(entities: step["entities"] as? Bool ?? false,tab: tab)
        case "tools": session.openTools(try XCTUnwrap(ToolSection(rawValue: try XCTUnwrap(step["section"] as? String))))
        case "palette": session.paletteTab = try XCTUnwrap(ScenePaletteTab(rawValue: try XCTUnwrap(step["tab"] as? String)))
        case "player":
            await session.players.loadIfNeeded()
            if let player = session.players.players.first {
                session.goToPlayer(player); await session.waitForPlayerGeometry()
            } else { note("no player profiles") }
        case "escape":
            for _ in 0..<(step["times"] as? Int ?? 1) { session.escapeWorkspace(); try await settle(100) }
        case "reset":
            pointer = nil
            _ = session.cancelGhost()
            if editing.isolation != nil { session.showWorld() }
            session.lightingShown = false
            if !session.sidePanelsShown { session.toggleSidePanels() }
            session.showWorkspace(.scene)
            session.choosePointerTool(.select)
            session.clearSelection()
            session.clearHover()
            session.clipMode = .off
            try await settle(100)
        case "undo": editing.undo()
        case "sleep": try await Task.sleep(for: .milliseconds(step["ms"] as? Int ?? 500))
        default: throw NSError(domain: "tour",code: 1,userInfo: [NSLocalizedDescriptionKey: "Unknown op \(op)"])
        }
        try await settle(step["settle"] as? Int ?? 150)
    }

    private func terrain() async throws {
        guard let coordinator = session.coordinator else { return }
        for _ in 0..<2400 {
            let status = await coordinator.statistics()
            if !status.errors.isEmpty || status.active == 0 && status.loaded+status.missing >= status.requested { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        let status = await coordinator.statistics()
        note("terrain did not settle · \(status.loaded+status.missing)/\(status.requested) active \(status.active)")
    }

    private func settle(_ milliseconds: Int) async throws {
        host.layoutSubtreeIfNeeded()
        if let editing = session.editing {
            await editing.waitForSelection()
            await editing.waitForAction()
            await editing.previewWork.wait()
            await editing.brushHoverWork.wait()
            await editing.placement.waitForTracking()
            await editing.isolationWork.wait()
            await editing.rotationWork.wait()
            await session.inspection.waitUntilIdle()
            await session.waitForFraming()
            try await terrain()
            await editing.projections.waitUntilIdle()
            await session.maps.waitUntilIdle()
            await editing.search.waitUntilIdle()
        }
        try await Task.sleep(for: .milliseconds(milliseconds))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        host.layoutSubtreeIfNeeded()
    }

    private func texture(width: Int,height: Int) throws -> any MTLTexture {
        let device = try XCTUnwrap(session.device)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm_srgb,width: max(1,width),height: max(1,height),mipmapped: false)
        descriptor.usage = [.renderTarget,.shaderRead]; descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    private func image(_ texture: any MTLTexture) throws -> CGImage {
        let width = texture.width,height = texture.height
        var pixels = [UInt8](repeating: 0,count: width*height*4)
        texture.getBytes(&pixels,bytesPerRow: width*4,from: MTLRegionMake2D(0,0,width,height),mipmapLevel: 0)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
        let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.noneSkipFirst.rawValue)
        return try XCTUnwrap(CGImage(width: width,height: height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: width*4,space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: info,provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent))
    }

    private func drawScene(_ viewport: MetalViewport) async throws -> CGImage {
        let camera = camera(for: viewport)
        viewport.updateGizmo(camera: camera)
        let target = try texture(width: Int((viewport.bounds.width*scale).rounded()),height: Int((viewport.bounds.height*scale).rounded()))
        for _ in 0..<3 { _ = try await SceneCapture.pixels(viewport.sceneFrame(texture: target,camera: camera),in: session) }
        return try image(target)
    }

    private func drawModel(_ canvas: NSView) async throws -> CGImage? {
        guard let renderer = session.renderer,let projections = session.editing?.projections,let model = projections.model,canvas.bounds.width > 4,canvas.bounds.height > 4 else { return nil }
        let target = try texture(width: Int((canvas.bounds.width*scale).rounded()),height: Int((canvas.bounds.height*scale).rounded()))
        try await renderer.setModel(model,revision: UInt64(projections.modelRevision))
        let aspect = Float(canvas.bounds.width/canvas.bounds.height)
        let frame = ModelFrame(texture: target,eye: projections.orbit.eye(center: model.center,radius: model.radius,aspect: aspect,projectionTangent: CameraSnapshot.tangent),center: model.center,aspect: aspect,animatedTextures: false,animatedEntities: false,time: 0)
        await withCheckedContinuation { (done: CheckedContinuation<Void,Never>) in
            Task { await renderer.drawModel(frame) { done.resume() } }
        }
        return try image(target)
    }

    private func stand(_ image: CGImage,in view: NSView) -> NSImageView {
        let picture = NSImageView(frame: view.bounds)
        picture.image = NSImage(cgImage: image,size: view.bounds.size)
        picture.imageScaling = .scaleAxesIndependently
        picture.imageFrameStyle = .none
        view.addSubview(picture,positioned: .below,relativeTo: nil)
        for layer in view.layer?.sublayers ?? [] where layer is CAMetalLayer { layer.isHidden = true }
        return picture
    }

    private func capture(_ name: String) async throws {
        mount()
        try await Task.sleep(for: .milliseconds(300))
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(100))
        host.layoutSubtreeIfNeeded()
        var stands: [NSImageView] = []
        defer { for picture in stands { picture.removeFromSuperview() } }
        if let editing = session.editing {
            note("\(name) gizmo: viewports \(find(MetalViewport.self,in: host).count) · cursorMode \(session.cursorMode) · displayedPlayer \(session.scenePlayer.entity != nil) · selectedPlayer \(session.scenePlayer.selected != nil) · sceneEntity \(editing.sceneEntity?.id ?? "-") · busy \(editing.busy) · axes \(editing.rotationAxes.count) · stamping \(editing.isStamping)")
        }
        if let viewport {
            stands.append(stand(try await drawScene(viewport),in: viewport))
        }
        for canvas in find(SelectionModelCanvas.self,in: host) {
            if let picture = try await drawModel(canvas) { stands.append(stand(picture,in: canvas)) }
        }
        host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(size.width*scale),pixelsHigh: Int(size.height*scale),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
        rep.size = size
        host.cacheDisplay(in: host.bounds,to: rep)
        if let pointer,let viewport,let context = NSGraphicsContext(bitmapImageRep: rep) {
            let local = NSPoint(x: pointer.x*viewport.bounds.width,y: viewport.isFlipped ? pointer.y*viewport.bounds.height : (1-pointer.y)*viewport.bounds.height)
            let point = viewport.convert(local,to: host),top = host.isFlipped ? point.y : host.bounds.height-point.y
            let cursor = NSCursor.arrow,image = cursor.image,pixels = Double(rep.pixelsWide)/size.width/max(1,Double(context.cgContext.ctm.a))
            if let picture = image.cgImage(forProposedRect: nil,context: context,hints: nil) {
                let width = image.size.width*pixels,height = image.size.height*pixels
                let x = (point.x-cursor.hotSpot.x)*pixels,y = (host.bounds.height-top-(image.size.height-cursor.hotSpot.y))*pixels
                context.cgContext.draw(picture,in: CGRect(x: x,y: y,width: width,height: height))
            }
        }
        if session.lightingShown,let context = NSGraphicsContext(bitmapImageRep: rep) {
            let panelSize = CGSize(width: 328,height: 540)
            let panel = NSHostingView(rootView: SceneLightingControls(session: session).controls.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle()))
            panel.appearance = NSAppearance(named: .aqua); panel.frame = NSRect(origin: .zero,size: panelSize); panel.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(200)); panel.layoutSubtreeIfNeeded()
            let panelRep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(panelSize.width*scale),pixelsHigh: Int(panelSize.height*scale),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            panelRep.size = panelSize
            panel.cacheDisplay(in: panel.bounds,to: panelRep)
            let unit = Double(rep.pixelsWide)/size.width/max(1,Double(context.cgContext.ctm.a))
            let origin = CGPoint(x: session.scenePanelWidth+8,y: 8+28+10)
            let frame = CGRect(x: origin.x*unit,y: (size.height-origin.y-panelSize.height)*unit,width: panelSize.width*unit,height: panelSize.height*unit)
            let cg = context.cgContext
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0,height: -3*unit),blur: 12*unit,color: NSColor.black.withAlphaComponent(0.35).cgColor)
            cg.setFillColor(NSColor(Appearance.paper).cgColor); cg.fill(frame)
            cg.restoreGState()
            if let picture = panelRep.cgImage { cg.draw(picture,in: frame) }
            cg.setStrokeColor(NSColor(Appearance.muted).cgColor); cg.setLineWidth(unit); cg.stroke(frame.insetBy(dx: unit/2,dy: unit/2))
        }
        try XCTUnwrap(rep.representation(using: .png,properties: [:])).write(to: output.appendingPathComponent(name+".png"))
    }
}
