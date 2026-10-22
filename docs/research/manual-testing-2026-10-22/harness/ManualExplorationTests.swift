import TestSupport
import Batch
import Formats
import DataEditing
import Editing
import Voxel
import Meshing
import MapsCore
import WorldModel
import Document
import Assets
import Rendering
import PixelUI
import SwiftUI
import AppKit
import Metal
import XCTest
@testable import Shell

@MainActor final class ManualExplorationTests: XCTestCase {
    private var records: [[String: Any]] = []
    private var output: URL { URL(fileURLWithPath: ProcessInfo.processInfo.environment["STRUCTURA_MANUAL_OUTPUT"]!) }

    private func record(_ name: String,_ success: Bool,_ detail: String) throws {
        records.append(["scenario": name,"passed": success,"detail": detail])
        try JSONSerialization.data(withJSONObject: records,options: [.prettyPrinted,.sortedKeys]).write(to: output.appendingPathComponent(name.contains("malformed") ? "malformed-observations.json" : "observations.json"))
        print("MANUAL \(success ? "PASS" : "FAIL") \(name): \(detail)")
    }

    private func settle(_ session: DocumentSession) async throws {
        guard let editing = session.editing else { return }
        await editing.waitForSelection(); await editing.waitForAction()
        await editing.previewWork.wait(); await editing.brushHoverWork.wait()
        await editing.placement.waitForTracking(); await editing.projections.waitUntilIdle()
        await session.inspection.waitUntilIdle()
        try await Task.sleep(for: .milliseconds(150))
    }

    private func capture(_ name: String,_ session: DocumentSession,size: CGSize = CGSize(width: 1040,height: 480)) async throws {
        PixelUI.registerFonts()
        let host = NSHostingView(rootView: WorkspaceView(session: session))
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

    func testExploratorySequences() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let original = try Data(contentsOf: fixture.file)
        try original.write(to: output.appendingPathComponent("source.nbt"))
        session.startSelecting(); session.frameSelection(); await session.waitForFraming()
        let chest = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(chest,extending: false); try await settle(session)
        session.openDataEditor(tab: .inventory); try await settle(session)
        try await capture("01-chest-inventory-minimum",session)
        let draft = try XCTUnwrap(editing.objectModel.drafts.current(.block(chest)))
        let input = draft.inventory.editor(key: "Items",path: [],dataVersion: 3955)
        input.choose(2,entries: [:]); input.item = "minecraft:diamond"; input.countText = "many"
        EditorCommand.save.perform(in: session); await session.waitForDataAcceptance(); try await settle(session)
        try record("invalid quantity keeps the document and pending input",try Data(contentsOf: fixture.file) == original && input.countText == "many",editing.statusModel.fileMessage)
        try await capture("02-invalid-inventory-minimum",session)
        input.countText = "7"
        session.closeDataEditor(); editing.choose(.init(x: 7,y: 0,z: 5),extending: false); try await settle(session)
        editing.choose(chest,extending: false); try await settle(session); session.openDataEditor(tab: .inventory)
        let returned = try XCTUnwrap(editing.objectModel.drafts.current(.block(chest))).inventory.editor(key: "Items",path: [],dataVersion: 3955)
        try record("unaccepted item survives selecting another block",returned.item == "minecraft:diamond" && returned.countText == "7","item=\(returned.item) count=\(returned.countText) slot=\(String(describing: returned.selected))")
        try await capture("03-return-to-pending-item",session)
        let invalid = fixture.root.appendingPathComponent("broken.nbt")
        try Data([10,0,0,1,2,3]).write(to: invalid)
        session.open(invalid,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        try record("failed Open keeps the editor and its draft",session.editing === editing && returned.countText == "7",session.status+" · "+session.details)
        try await capture("04-failed-open-with-pending-draft",session)
        EditorCommand.save.perform(in: session); await session.waitForDataAcceptance(); try await settle(session)
        let saved = try StructureFormat.read(fixture.file)
        try Data(contentsOf: fixture.file).write(to: output.appendingPathComponent("saved-inventory.nbt"))
        let stored = saved.objects.first?.data["Items"]?.items.first
        try record("corrected item Save writes one typed item",stored?["id"] == .string("minecraft:diamond") && stored?["count"] == .int(7),"\(String(describing: stored)) · \(editing.statusModel.fileMessage)")
        try await capture("05-saved-after-open-error",session)
        session.closeDataEditor(); editing.select(BlockSelection(.init(x: 4,y: 0,z: 4),.init(x: 6,y: 1,z: 7))); try await settle(session)
        editing.copy(.copy); await editing.waitForAction()
        editing.paste(followCursor: false); _ = editing.movePreview(to: .init(x: -4,y: 2,z: -3)); try await settle(session)
        let before = try XCTUnwrap(editing.preview?.placement)
        for _ in 0..<4 { editing.transform(mirror: false); await editing.waitForAction() }
        for _ in 0..<2 { editing.transform(mirror: true); await editing.waitForAction() }
        let after = try XCTUnwrap(editing.preview?.placement)
        try record("four turns and two mirrors retain the placement",before.origin == after.origin && before.clipboard.size == after.clipboard.size && before.clipboard.indices == after.clipboard.indices && before.clipboard.palette == after.clipboard.palette && before.clipboard.objects == after.clipboard.objects && before.clipboard.entities == after.clipboard.entities,"origin \(before.origin) → \(after.origin); size \(before.clipboard.size) → \(after.clipboard.size)")
        try await capture("06-negative-paste-preview",session)
        editing.apply(); try await settle(session)
        let pastedPoint = BlockPosition(x: after.origin.x+1,y: after.origin.y+1,z: after.origin.z+1)
        let pasted = try await editing.document.readSelection(BlockSelection(pastedPoint,pastedPoint))
        try record("Paste preserves typed chest fields",pasted.objects.first?.data["CustomChest"] == .long(99) && pasted.objects.first?.data["Items"]?.items.first?["count"] == .int(7),"\(pasted.objects)")
        editing.undo(); try await settle(session)
        editing.redo(); try await settle(session)
        let redone = try await editing.document.readSelection(BlockSelection(pastedPoint,pastedPoint))
        try record("Undo then Redo restores the pasted chest",redone.objects == pasted.objects,"objects=\(redone.objects.count)")
        try await capture("07-negative-paste-redo",session)
        let destination = output.appendingPathComponent("saved-expanded.nbt")
        try await editing.saveAccepted()
        try Data(contentsOf: fixture.file).write(to: destination)
        try record("saved expanded structure reopens",try StructureFormat.read(destination).objects.count == 2,"\(destination.path)")
        for tab in [ScenePaletteTab.blocks,.entities,.items,.effects] {
            session.choosePointerTool(.paint); session.choosePaletteTab(tab); try await settle(session)
            try await capture("08-palette-"+tab.rawValue,session)
        }
        let issues = session.issues.issues.map(\.text)
        try JSONSerialization.data(withJSONObject: issues,options: [.prettyPrinted]).write(to: output.appendingPathComponent("issues.json"))
        await session.shutdown()
    }
    func testMalformedBlockDataInTheEditor() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        let materials = try XCTUnwrap(session.editing?.exportMaterials)
        let file = fixture.root.appendingPathComponent("unexpected-blocks.nbt")
        try FileManager.default.copyItem(at: output.appendingPathComponent("batch/blocks-string.nbt"),to: file)
        session.open(file,preparedMaterials: materials); await session.waitForOpening(); try await settle(session)
        let opened = session.editing?.structure?.file == file
        try record("malformed blocks field must reject Open",!opened,"opened=\(opened); status=\(session.status); details=\(session.details)")
        try await capture("09-malformed-blocks-open",session)
        guard opened,let editing = session.editing else { await session.shutdown(); return }
        let beforeIssues = session.issues.issues.map(\.text)
        try JSONSerialization.data(withJSONObject: beforeIssues,options: [.prettyPrinted]).write(to: output.appendingPathComponent("malformed-open-issues.json"))
        let p = BlockPosition.zero
        editing.select(BlockSelection(p,p)); await editing.waitForSelection()
        editing.chooseMaterial("minecraft:gold_block"); editing.propose(erase: false)
        await editing.waitForAction(); await editing.previewWork.wait()
        editing.apply(); await editing.waitForAction()
        try await editing.saveAccepted()
        let bytes = try Data(contentsOf: file)
        try bytes.write(to: output.appendingPathComponent("malformed-saved-in-editor.nbt"))
        let root = try StructureFormat.load(bytes,text: false)
        let original = try StructureFormat.load(Data(contentsOf: output.appendingPathComponent("batch/blocks-string.nbt")),text: false)
        try record("malformed blocks must not be silently replaced by Save",root.root["blocks"] == original.root["blocks"] && root.blocks == nil,"original blocks=\(String(describing: original.root["blocks"])); saved blocks count=\(root.blocks?.count ?? -1)")
        try await capture("10-malformed-blocks-saved",session)
        await session.shutdown()
    }

    func testPaletteAtMinimumHeight() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session
        session.dismissOpeningFailure()
        session.startSelecting(); session.choosePointerTool(.paint)
        session.choosePaletteTab(.effects); try await settle(session)
        try await capture("11-effects-480",session)
        try await capture("12-effects-700",session,size: CGSize(width: 1040,height: 700))
        session.choosePaletteTab(.entities); try await settle(session)
        try await capture("13-entities-480",session)
        await session.shutdown()
    }

}
