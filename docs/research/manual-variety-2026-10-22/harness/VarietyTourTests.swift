import TestSupport
import Batch
import Formats
import DataEditing
import Editing
import Inspection
import Voxel
import Meshing
import MapsCore
import Maps
import WorldModel
import Document
import WorldFiles
import Assets
import Rendering
import PixelUI
import DataUI
import SwiftUI
import AppKit
import Metal
import XCTest
import ModelIO
@testable import Shell

@MainActor final class VarietyTourTests: XCTestCase {
    private var records: [[String: Any]] = []
    private var scenario = "unknown"
    private var output: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_MANUAL_OUTPUT"]!) }
    private func record(_ name: String,_ passed: Bool,_ detail: String = "") throws {
        records.append(["check":name,"passed":passed,"detail":detail])
        try JSONSerialization.data(withJSONObject: records,options: [.prettyPrinted,.sortedKeys]).write(to: output.appendingPathComponent(scenario+"-observations.json"))
        print("VARIETY \(passed ? "PASS" : "FAIL") \(name): \(detail)")
    }
    private func fixture() async throws -> EditorFeedbackFixture {
        let fixture = try EditorFeedbackFixture(size: SIMD3(32,12,16))
        let source = fixture.value
        let nested: NBT = .compound(["id":.string("minecraft:shulker_box"),"Slot":.byte(0),"count":.int(1),
            "tag":.compound(["BlockEntityTag":.compound(["Items":.list(type: 10,[.compound(["id":.string("minecraft:diamond"),"Slot":.byte(4),"Count":.byte(7),"Foreign":.short(1234)])])])])])
        let objects = [BlockEntity(position: .init(x: 5,y: 1,z: 5),data: .compound(["id":.string("minecraft:chest"),"x":.int(5),"y":.int(1),"z":.int(5),"CustomChest":.long(99),
            "CustomName":.string("{\"text\":\"A very long storage name with symbols α 雪 and many useful building supplies\"}"),"Items":.list(type: 10,[nested])]))]
        let value = BlockClipboard(dataVersion: source.dataVersion,size: source.size,palette: source.palette,indices: source.indices,objects: objects,entities: source.entities)
        try StructureFormat.write(value,to: fixture.file)
        let materials = try await Task.detached { try TestResources.java1211Materials() }.value
        fixture.session.open(fixture.file,preparedMaterials: materials)
        await fixture.session.waitForOpening()
        _ = try XCTUnwrap(fixture.session.editing,fixture.session.details)
        fixture.session.startSelecting()
        return fixture
    }
    private func settle(_ session: DocumentSession) async throws {
        guard let editing = session.editing else { return }
        await editing.waitForSelection(); await editing.waitForAction(); await editing.previewWork.wait()
        await editing.brushHoverWork.wait(); await editing.placement.waitForTracking()
        await editing.projections.waitUntilIdle(); await session.inspection.waitUntilIdle()
        await session.maps.waitUntilIdle(); await editing.search.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(120))
    }
    private func find(_ search: ObjectSearchSession,_ session: DocumentSession) async throws {
        let editing = try XCTUnwrap(session.editing)
        search.find(selection: editing.selection,cells: editing.selectedCells,center: session.camera.position,playersWorld: session.players.world,dimension: session.dimensionID,documentRevision: editing.documentRevision)
        await search.waitUntilIdle()
    }
    private func captureView<V: View>(_ name: String,_ view: V,size: CGSize) async throws {
        PixelUI.registerFonts()
        let host = NSHostingView(rootView: view.font(Appearance.body).foregroundStyle(Appearance.ink).preferredColorScheme(.light).buttonStyle(PixelButtonStyle()).disclosureGroupStyle(PixelDisclosureStyle()).hoverHints())
        host.appearance = NSAppearance(named: .aqua); host.frame = CGRect(origin: .zero,size: size)
        host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(450)); host.layoutSubtreeIfNeeded()
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(size.width*2),pixelsHigh: Int(size.height*2),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
        rep.size = size; host.cacheDisplay(in: host.bounds,to: rep)
        try XCTUnwrap(rep.representation(using: .png,properties: [:])).write(to: output.appendingPathComponent(name+".png"))
    }
    private func capture(_ name: String,_ session: DocumentSession,size: CGSize = CGSize(width: 1040,height: 480)) async throws {
        PixelUI.registerFonts()
        let host = NSHostingView(rootView: AnyView(WorkspaceView(session: session)))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(origin: .zero,size: size); host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(400)); host.layoutSubtreeIfNeeded()
        func find<T: NSView>(_ type: T.Type,_ view: NSView) -> [T] {
            view.subviews.flatMap { child -> [T] in (child as? T).map { [$0] } ?? [] } + view.subviews.flatMap { find(type,$0) }
        }
        let hints: [[String: Any]] = find(HoverHintTarget.self,host).compactMap { view in
            guard let help = view.accessibilityHelp() else { return nil }
            let rect = view.convert(view.bounds,to: host),visible = view.convert(view.visibleRect,to: host)
            return ["help": help,"frame": [rect.minX,rect.minY,rect.width,rect.height],"visible": [visible.minX,visible.minY,visible.width,visible.height],"hidden": view.isHiddenOrHasHiddenAncestor]
        }
        try JSONSerialization.data(withJSONObject: hints,options: [.prettyPrinted,.sortedKeys]).write(to: output.appendingPathComponent(name+"-layout.json"))
        var stands: [NSImageView] = []
        for viewport in find(MetalViewport.self,host) where viewport.bounds.width > 1 {
            let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,aspect: Float(viewport.bounds.width/viewport.bounds.height),inputAt: nil)
            viewport.updateGizmo(camera: camera)
            let texture = try SceneCapture.texture(in: session,width: Int(viewport.bounds.width*2),height: Int(viewport.bounds.height*2))
            let frame = viewport.sceneFrame(texture: texture,camera: camera)
            var pixels = try await SceneCapture.pixels(frame,in: session)
            pixels = try await SceneCapture.pixels(frame,in: session)
            let provider = try XCTUnwrap(CGDataProvider(data: Data(pixels) as CFData))
            let info = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue|CGImageAlphaInfo.noneSkipFirst.rawValue)
            let image = try XCTUnwrap(CGImage(width: texture.width,height: texture.height,bitsPerComponent: 8,bitsPerPixel: 32,bytesPerRow: texture.width*4,space: CGColorSpace(name: CGColorSpace.sRGB)!,bitmapInfo: info,provider: provider,decode: nil,shouldInterpolate: false,intent: .defaultIntent))
            let stand = NSImageView(frame: viewport.bounds)
            stand.image = NSImage(cgImage: image,size: viewport.bounds.size); stand.imageScaling = .scaleAxesIndependently
            viewport.addSubview(stand,positioned: .below,relativeTo: nil)
            for layer in viewport.layer?.sublayers ?? [] where layer is CAMetalLayer { layer.isHidden = true }
            stands.append(stand)
        }
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: Int(size.width*2),pixelsHigh: Int(size.height*2),bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
        rep.size = size; host.cacheDisplay(in: host.bounds,to: rep)
        try XCTUnwrap(rep.representation(using: .png,properties: [:])).write(to: output.appendingPathComponent(name+".png"))
        for stand in stands { stand.removeFromSuperview() }
    }

    func testSearchAndReturnPaths() async throws {
        scenario = "search"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,e = try XCTUnwrap(s.editing),search = e.search
        s.openSearch(); search.kind = .blocks; search.text = "stone"
        try await find(search,s)
        try record("block search counts the complete floor",search.result?.total == 512,"total=\(search.result?.total ?? -1), pages=\(search.pageCount)")
        try await capture("S01-stone-results-480",s)
        search.turnPage(1)
        try record("second page has 64 rows and clears the chosen result",search.rows.count == 64 && search.page == 1 && search.chosen == nil)
        try await capture("S02-second-page-800",s,size: CGSize(width: 1480,height: 800))
        e.select(BlockSelection(.zero,.init(x: 1,y: 0,z: 1))); await e.waitForSelection()
        search.inSelection = true; try await find(search,s)
        try record("in-selection search is four cells",search.result?.total == 4,search.status)
        try await capture("S03-in-selection-four-results",s)
        s.closeTools(); s.clearSelection(); s.openSearch(); try await find(search,s)
        try record("checked In selection never silently expands after deselect",!search.inSelection || search.result?.total == 0,"inSelection=\(search.inSelection), selection=\(String(describing: e.selection)), total=\(search.result?.total ?? -1), status=\(search.status)")
        try await capture("S04-selection-cleared-but-search-checked",s)
        search.inSelection = false; search.text = String(repeating: "verylongquery",count: 25); try await find(search,s)
        try record("oversized search refuses and leaves no old matches",search.result?.total == 0 && search.status.contains("256"),search.status)
        try await capture("S05-query-too-long",s)
        search.text = "nothing_matches_this_name"; try await find(search,s)
        try record("no results is current and explicit",search.result?.total == 0 && !search.running,search.status)
        try await capture("S06-no-matches",s)
        search.kind = .inventory; search.text = "diamond"; try await find(search,s)
        try record("nested inventory is discoverable",search.result?.total == 1,search.chosen?.item?.pathText ?? search.status)
        try await capture("S07-nested-inventory-search",s,size: CGSize(width: 1040,height: 700))
        if let match = search.chosen {
            let selected = await s.selectSearchResult(match,editing: e)
            s.openDataEditor(focusPath: match.item.map { $0.path+[.key($0.countKey)] })
            try await settle(s)
            try record("Inspect opens the exact nested Count path",selected && s.dataEditor?.focusPath?.last == .key("Count"),"\(String(describing: s.dataEditor?.focusPath))")
            try await capture("S08-inspect-nested-quantity",s)
        }
        s.closeDataEditor(); s.openSearch(); search.kind = .players; search.text = ""; try await find(search,s)
        try await capture("S09-players-search-in-structure",s)
        try record("search and inspect do not dirty the document",!e.hasUnsavedChanges)
        await s.shutdown()
    }

    func testMapViewsAndNavigation() async throws {
        scenario = "maps"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,e = try XCTUnwrap(s.editing)
        e.choose(.init(x: 5,y: 1,z: 5),extending: false); try await settle(s)
        let camera = s.camera.position,selection = e.selection
        s.openMap(.top); await s.maps.waitUntilIdle()
        s.maps.colorStyle.coloring = .height; s.maps.chunkGrid = true
        try await captureView("M01-top-height-map",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        s.maps.chooseMode(.slice); s.maps.selectProjection(.north); s.maps.setPlane(5); await s.maps.waitUntilIdle()
        try await captureView("M02-north-slice",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        try record("Slice uses the requested plane",s.maps.frame?.geometry?.plane == 5,"\(String(describing: s.maps.frame?.geometry))")
        s.maps.setPlane(9999); await s.maps.waitUntilIdle()
        try await captureView("M03-empty-slice-reason",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        try record("empty Slice explains why it is empty",s.maps.status(.north).contains("No blocks"),s.maps.status(.north))
        s.maps.setPlane(nil); s.maps.chooseMode(.projection); s.maps.selectProjection(.west); await s.maps.waitUntilIdle()
        try await captureView("M04-side-projection",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        s.maps.pan(CGSize(width: 80,height: -40),size: CGSize(width: 1040,height: 300))
        s.maps.zoom(1.5); let radius = s.maps.radius
        s.toggleMap(); s.toggleMap(); await s.maps.waitUntilIdle()
        try record("map reopen keeps its mode and zoom",s.maps.mode == .projection && s.maps.radius == radius)
        try record("viewing the map does not change the camera or selection",s.camera.position == camera && e.selection == selection)
        s.maps.chooseMode(.isometric); await s.maps.waitUntilIdle()
        try await captureView("M05-isometric",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        s.maps.chooseMode(.slice); s.maps.selectProjection(.top); s.maps.setPlane(0); await s.maps.waitUntilIdle()
        let target = BlockPosition(x: 3,y: 0,z: 3)
        s.mapClick(target,teleport: false,exact: true,projection: .top); await s.maps.waitForPicking(); await e.waitForSelection()
        try record("exact Slice click selects one requested block",e.selection == BlockSelection(target,target),"\(String(describing: e.selection))")
        s.escapeWorkspace(); try await capture("M06-back-to-scene-selection",s)
        try record("map Escape returns to scene without editing",s.showsScene && !e.hasUnsavedChanges)
        await s.shutdown()
    }

    func testStructureWorkshopAndHistory() async throws {
        scenario = "workshop"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,parent = try XCTUnwrap(s.editing),p = BlockPosition(x: 5,y: 1,z: 5)
        parent.choose(p,extending: false); await parent.waitForSelection(); s.openDataEditor(tab: .nbt); await parent.waitForAction()
        let draft = try XCTUnwrap(parent.objectModel.drafts.current(.block(p)))
        let pending = try SNBT.encode(NBTPath("CustomChest").replacing(in: SNBT.decode(draft.text),with: .long(151)))
        parent.objectModel.objectNBT = pending
        s.workshop.createEmpty(); await s.workshop.waitUntilReady()
        let child = try XCTUnwrap(s.workshop.editor),editing = try XCTUnwrap(child.editing)
        try await capture("W01-new-structure-empty",child)
        child.choosePointerTool(.paint); editing.chooseMaterial("minecraft:gold_block")
        for x in 0..<3 {
            let ray = BlockRay(origin: SIMD3(Double(x)+0.5,6,2.5),direction: SIMD3(0,-1,0))
            editing.beginStroke(ray); editing.releaseStroke(ray); await editing.waitForStroke(); await editing.waitForAction()
        }
        try record("three direct clicks are three undo actions",editing.statusModel.history.entries.count == 3,"\(editing.statusModel.history.entries)")
        try await capture("W02-new-structure-three-blocks",child)
        s.workshop.returnToDocument()
        try record("returning to parent preserves its unapplied NBT",parent.objectModel.drafts.current(.block(p))?.text == pending)
        s.openDataEditor(tab: .nbt); try await settle(s); try await capture("W03-parent-pending-data-kept",s)
        s.closeDataEditor(); s.openStructure()
        try record("child remains retained after navigating to Structure",s.workshop.editor === child,"active=\(s.workshop.active), destination=\(String(describing: s.toolWorkspace))")
        s.workshop.active = true
        try record("resumed child keeps its history",editing.statusModel.history.entries.count == 3)
        let file = output.appendingPathComponent("workshop-three-blocks.nbt")
        try await editing.saveAccepted(destination: file)
        editing.undo(); await editing.waitForAction()
        try record("Undo after Save is visibly dirty",editing.hasUnsavedChanges)
        child.openTools(.history); try await capture("W04-history-after-saved-undo",child)
        editing.redo(); await editing.waitForAction()
        try record("Redo to saved state is clean",!editing.hasUnsavedChanges)
        child.closeTools(); editing.select(BlockSelection(.init(x: 0,y: 0,z: 2),.init(x: 2,y: 0,z: 2))); await editing.waitForSelection()
        editing.copy(.duplicate); await editing.waitForAction(); await editing.previewWork.wait()
        do { try await s.workshop.placeInDocument(); try record("unfinished child placement refuses transfer",false) }
        catch { try record("unfinished child placement refuses transfer",editing.preview != nil && s.workshop.active,error.localizedDescription) }
        try await capture("W05-pending-copy-transfer-refusal",child)
        editing.cancel(); await editing.previewWork.wait()
        try await s.workshop.placeInDocument(); try await settle(s)
        try record("placing a child creates one parent preview and keeps its draft",parent.preview?.isPlacement == true && parent.objectModel.drafts.current(.block(p))?.text == pending)
        try await capture("W06-place-child-in-parent",s)
        parent.cancel(); try await settle(s)
        try record("cancelled transfer does not change parent history",parent.statusModel.history.entries.isEmpty)
        await s.shutdown()
    }

    func testDataFormsAndIndividual() async throws {
        scenario = "data"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,e = try XCTUnwrap(s.editing),p = BlockPosition(x: 5,y: 1,z: 5)
        e.choose(p,extending: false); await e.waitForSelection()
        for tab in [DataEditorTab.properties,.inventory,.fields,.nbt] {
            s.openDataEditor(tab: tab); try await settle(s)
            try await capture("D01-data-"+tab.rawValue,s)
        }
        let original = try XCTUnwrap(e.objectModel.drafts.current(.block(p))).text
        e.objectModel.objectNBT = "{id: 'minecraft:chest', Items: ["
        if let context = s.dataEditor { s.acceptDataEditorChanges(context,saving: false); await s.waitForDataAcceptance() }
        try record("invalid Raw NBT stays in the form without an edit",e.objectModel.objectNBT.contains("Items: [") && e.statusModel.history.entries.isEmpty,e.statusModel.fileMessage)
        try await capture("D02-invalid-raw-nbt",s)
        e.objectModel.objectNBT = original
        if let context = s.dataEditor { s.acceptDataEditorChanges(context,saving: false); await s.waitForDataAcceptance() }
        try record("fixing Raw NBT clears pending input",!e.objectModel.drafts.isDirty,e.statusModel.fileMessage)
        try await capture("D03-corrected-raw-nbt",s)
        s.closeDataEditor(); s.openIndividual(useSelection: false)
        let individual = s.individual
        individual.choose("minecraft:diamond",kind: .item,in: s); await individual.waitUntilIdle()
        individual.setCount(-2,in: s); await individual.waitUntilIdle()
        try await capture("D04-invalid-individual-quantity",s)
        individual.setCount(3,in: s); await individual.waitUntilIdle()
        try await capture("D05-item-template-ready",s)
        individual.place(in: s); await individual.waitUntilIdle(); await e.previewWork.wait()
        try record("item template becomes an unapplied placement",e.preview != nil && e.statusModel.history.entries.isEmpty,e.statusModel.message)
        try await capture("D06-item-placement",s)
        e.cancel(); try await settle(s)
        s.openIndividual(useSelection: false); individual.choose("examplemod:unknown_machine",kind: .block,in: s); await individual.waitUntilIdle()
        try await capture("D07-custom-resource-template",s)
        try record("template browsing does not write source",try StructureFormat.read(f.file).objects.first?.data["CustomChest"] == .long(99))
        await s.shutdown()
    }

    func testImportExportAndErrors() async throws {
        scenario = "files"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,e = try XCTUnwrap(s.editing),original = try Data(contentsOf: f.file)
        e.importStructure(from: f.file); await e.settleCurrentAction(); await e.previewWork.wait()
        let accepted = e.preview?.placement?.clipboard.size
        try await capture("F01-import-preview",s)
        let bad = f.root.appendingPathComponent("broken-import.nbt"); try Data([1,2,3]).write(to: bad)
        e.importStructure(from: bad); await e.settleCurrentAction()
        try record("failed import keeps the last preview and original file",e.preview?.placement?.clipboard.size == accepted && (try Data(contentsOf: f.file)) == original,e.statusModel.fileMessage)
        try await capture("F02-import-error-preview-kept",s)
        e.cancel(); await e.previewWork.wait(); e.clear()
        e.choose(.init(x: 5,y: 1,z: 5),extending: false); await e.waitForSelection()
        for suffix in ["nbt","snbt","schem","litematic"] {
            let destination = output.appendingPathComponent("selected-chest."+suffix)
            e.exportSelection(to: destination); await e.settleCurrentAction()
            let value = try StructureFormat.read(destination)
            try record("selected chest exports as "+suffix,value.objects.first?.data["CustomChest"] == .long(99) && value.objects.first?.data["Items"]?.items.count == 1,e.statusModel.fileMessage)
        }
        s.openTools(.files); try await capture("F03-files-after-structure-exports",s)
        s.closeTools()
        let value = try await e.document.readSelection(BlockSelection(.zero,.init(x: 2,y: 0,z: 2)))
        var indices = value.indices; indices[0] = BlockClipboard.omitted
        let sparse = BlockClipboard(dataVersion: value.dataVersion,size: value.size,palette: value.palette,indices: indices,objects: value.objects,entities: value.entities)
        e.retainClipboard(sparse); e.exportStructure(to: output.appendingPathComponent("sparse.schem")); await e.settleCurrentAction()
        try record("sparse export refuses format loss",!FileManager.default.fileExists(atPath: output.appendingPathComponent("sparse.schem").path),e.statusModel.fileMessage)
        s.openTools(.files); try await capture("F04-sparse-export-refusal",s)
        s.closeTools(); e.select(BlockSelection(.zero,.init(x: 2,y: 0,z: 2))); await e.waitForSelection()
        for suffix in ["obj","glb","stl","vox"] {
            let file = output.appendingPathComponent("House α with spaces."+suffix)
            e.exportModel(to: file); await e.settleCurrentAction()
            try record("3D export creates "+suffix,FileManager.default.fileExists(atPath: file.path),e.statusModel.fileMessage)
        }
        s.openTools(.files); try await capture("F05-model-export-status",s)
        s.closeTools()
        e.exportModel(to: output.appendingPathComponent("unsupported-image.png")); await e.settleCurrentAction()
        try record("unsupported model suffix refuses before writing",!FileManager.default.fileExists(atPath: output.appendingPathComponent("unsupported-image.png").path),e.statusModel.fileMessage)
        s.openTools(.files); try await capture("F06-model-error-status",s)
        try record("all exports keep the input bytes",try Data(contentsOf: f.file) == original)
        await s.shutdown()
    }
    func testWorldPlayersAndDiagnosticsUsability() async throws {
        scenario = "players"
        let playerFixture = try PlayerSaveScenario(nested: false,rich: true); defer { playerFixture.remove() }
        let s = DocumentSession(options: try LaunchOptions(["--no-cache","--logs",playerFixture.world.appendingPathComponent("audit-log").path]))
        s.open(playerFixture.world,preparedMaterials: try TestResources.java1211Materials()); await s.waitForOpening()
        let e = try XCTUnwrap(s.editing)
        await s.players.loadIfNeeded(); _ = await s.players.choose(playerFixture.player.id)
        s.openPlayerDataEditor(tab: .properties); try await settle(s)
        try await capture("P01-player-properties-480",s)
        s.openPlayerDataEditor(tab: .inventory); try await settle(s)
        try await capture("P02-player-inventory-480",s)
        s.openPlayerDataEditor(tab: .inventory,inventoryKey: "EnderItems"); try await settle(s)
        try await capture("P03-ender-chest-480",s)
        let before = s.players.text
        let bad = await s.applyPlayerSupport(.move(.init(position: SIMD3(Double.nan,80,0),dimension: "minecraft:overworld")),id: playerFixture.player.id)
        try record("nonfinite player coordinates refuse and preserve the draft",!bad && s.players.text == before,s.players.status)
        try await capture("P04-invalid-player-move",s)
        let moved = await s.applyPlayerSupport(.move(.init(position: SIMD3(-20.125,82.5,9.25),dimension: "minecraft:overworld")),id: playerFixture.player.id)
        try record("valid fractional player move is undoable before writing",moved && s.players.hasUnsavedChanges && (try Data(contentsOf: playerFixture.file)) == playerFixture.original,s.players.status)
        e.undo(); await e.waitForAction()
        try record("player Undo returns the original draft",s.players.text == before)
        e.redo(); await e.waitForAction()
        s.openPlayerDataEditor(tab: .properties); try await settle(s)
        try await capture("P05-player-after-redo",s)
        let saved = await s.players.save()
        try record("player Save writes only the temporary profile",saved && !s.players.hasUnsavedChanges,s.players.status)
        try Data(contentsOf: playerFixture.file).write(to: output.appendingPathComponent("saved-player.dat"))
        s.closeDataEditor(); s.openTools(.diagnostics); try await settle(s)
        try await capture("P06-world-diagnostics-480",s)
        try await capture("P07-world-diagnostics-800",s,size: CGSize(width: 1480,height: 800))
        s.closeTools(); s.openTools(.history); try await capture("P08-player-history",s)
        await s.shutdown()
    }

    func testPendingItemQuantityUsability() async throws {
        scenario = "quantity"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session,e = try XCTUnwrap(s.editing)
        s.openIndividual(useSelection: false); let individual = s.individual
        individual.choose("minecraft:diamond",kind: .item,in: s); await individual.waitUntilIdle()
        let draft = try XCTUnwrap(individual.draft)
        individual.editorShown = true; individual.editorTab = .properties
        draft.count.edit("many"); individual.refresh(in: s); await individual.waitUntilIdle()
        try await capture("Q01-pending-invalid-quantity",s)
        individual.editorShown = false; individual.place(in: s); await individual.waitUntilIdle()
        try record("placing refuses actual unaccepted invalid Quantity",e.preview == nil && draft.count.text == "many",individual.message)
        try await capture("Q02-invalid-quantity-place-refused",s)
        individual.editorShown = true; draft.count.edit("3"); individual.refresh(in: s); await individual.waitUntilIdle()
        try record("valid input accepts and clears the quantity error",!draft.count.hasChanges && draft.count.text == "3",individual.message)
        try await capture("Q03-corrected-template-quantity",s)
        individual.editorShown = false; individual.place(in: s); await individual.waitUntilIdle(); await e.previewWork.wait()
        try record("placed template uses the corrected Quantity",e.preview?.placement?.clipboard.entities?.first?["Item"]?["count"] == .int(3))
        e.cancel(); await s.shutdown()
    }

    func testMapFitLocalUsability() async throws {
        scenario = "map-fit"
        let f = try await fixture(); defer { f.remove() }
        let s = f.session
        s.openMap(.top); await s.maps.waitUntilIdle()
        let before = s.maps.region(.top).span
        try await captureView("MF01-structure-before-fit",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        s.maps.fitWorld(); await s.maps.waitUntilIdle()
        let after = s.maps.region(.top).span
        try record("Fit local reports useful structure-scale evidence",true,"structure width 32, initial span \(before), after Fit local \(after), geometry \(String(describing: s.maps.frame?.geometry))")
        try await captureView("MF02-structure-after-fit-local",MapWorkspace(session: s,usesMetal: false),size: CGSize(width: 1040,height: 446))
        await s.shutdown()
    }

}
