import AppKit
import CoreText
import Document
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

@MainActor final class InspectorInstanceTests: XCTestCase {
    func testIconAndNameShareImmediateSingleDoubleAndAccessibleActions() throws {
        if let font = PixelUI.bundle.url(forResource: "Monocraft",withExtension: "ttf") { CTFontManagerRegisterFontsForURL(font as CFURL,.process,nil) }
        for compact in [true,false] {
            var frames: [Bool] = []
            let identity = SelectionIdentity(title: "Sheep",kind: "Creature",detail: "The selected saved sheep.")
            let content = ObjectIdentityHeader(identity: identity,source: compact ? nil : "World · Test",compact: compact,activate: { frames.append($0) })
                .frame(width: 304).foregroundStyle(Appearance.ink).preferredColorScheme(.light).background(Appearance.paper)
            let height: CGFloat = compact ? 28 : 52
            let host = NSHostingView(rootView: content)
            host.frame = CGRect(x: 0,y: 0,width: 304,height: height)
            host.layoutSubtreeIfNeeded()
            let control = try XCTUnwrap(descendants(host).compactMap { $0 as? InstanceIdentityControl }.first)
            XCTAssertEqual(control.accessibilityLabel(),"Sheep")
            XCTAssertTrue(control.accessibilityHelp()?.contains("Double-click") == true)
            XCTAssertTrue(control.accessibilityHelp()?.contains("source document") == true)
            XCTAssertGreaterThanOrEqual(control.bounds.width,288)
            for x in [CGFloat(14),100] {
                let point = CGPoint(x: x,y: control.bounds.midY)
                XCTAssertTrue(control.hitTest(point) === control)
                for count in [1,2] {
                    let location = control.convert(point,to: nil)
                    let down = try mouse(.leftMouseDown,at: location,count: count)
                    let up = try mouse(.leftMouseUp,at: location,count: count)
                    control.mouseDown(with: down); control.mouseUp(with: up)
                    XCTAssertEqual(frames.last,count == 2)
                }
            }
            XCTAssertEqual(frames,[false,true,false,true])
            XCTAssertTrue(control.accessibilityPerformPress())
            let frameAction = try XCTUnwrap(control.accessibilityCustomActions()?.first)
            XCTAssertEqual(frameAction.name,"Frame instance")
            XCTAssertTrue(try XCTUnwrap(frameAction.handler)())
            XCTAssertEqual(frames.suffix(2),[false,true])
            control.mouseDown(with: try mouse(.leftMouseDown,at: .zero,count: 1))
            control.mouseUp(with: try mouse(.leftMouseUp,at: CGPoint(x: 500,y: 500),count: 1))
            XCTAssertEqual(frames.count,6)
            if let folder = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                for scale in [1,2] {
                    let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: 304*scale,pixelsHigh: Int(height)*scale,bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
                    bitmap.size = host.bounds.size
                    host.cacheDisplay(in: host.bounds,to: bitmap)
                    try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent("instance-header-\(compact ? "compact" : "source")-\(scale)x.png"))
                }
            }
        }
    }

    func testSameNamedEntitiesSelectExactUUIDAndDoubleClickMatchesFrameSelection() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:sheep"); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let sheep = try WorldEntity.read(.list(type: 10,fixture.value.entities ?? []))
        editing.select(sheep[0]); await editing.waitForSelection()
        let instance = try XCTUnwrap(InspectedInstance(in: session))
        editing.select(sheep[1])
        let camera = session.camera,bytes = try Data(contentsOf: fixture.file),history = await editing.document.history()
        await session.activateInstance(instance,frame: false)?.value
        XCTAssertEqual(editing.selectedEntity,sheep[0])
        XCTAssertEqual(session.cameraPresentation,CameraPresentation(camera))
        XCTAssertNotNil(editing.overlay?.outline)
        XCTAssertTrue(session.cursorMode)
        session.frameSelection(); await session.waitForFraming()
        let expected = session.cameraPresentation
        session.camera = camera
        await session.activateInstance(instance,frame: true)?.value
        XCTAssertEqual(session.cameraPresentation,expected)
        XCTAssertNotEqual(session.cameraPresentation,CameraPresentation(camera))
        let after = await editing.document.history()
        XCTAssertEqual(after,history)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await session.shutdown()
    }

    func testIndividualReturnsToItsBlockAndKeepsPendingNBTAndUnsavedHistory() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        session.openIndividual(); await session.individual.waitUntilIdle(); await editing.waitForAction()
        editing.objectModel.objectNBT = "{id: 'minecraft:chest', CustomChest: 123L, Items: []}"
        let pending = editing.objectModel.objectNBT,camera = session.cameraPresentation,history = await editing.document.history()
        let instance = try XCTUnwrap(session.individual.instance),bytes = try Data(contentsOf: fixture.file)
        await session.activateInstance(instance,frame: false)?.value
        XCTAssertEqual(editing.selection,BlockSelection(point,point))
        XCTAssertEqual(editing.objectModel.objectNBT,pending)
        XCTAssertEqual(session.cameraPresentation,camera)
        XCTAssertNil(session.toolWorkspace)
        let after = await editing.document.history()
        XCTAssertEqual(after,history)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        session.openIndividual(useSelection: false)
        session.individual.choose("minecraft:stone",kind: .block,in: session)
        await session.individual.waitUntilIdle()
        XCTAssertNil(session.individual.instance)
        await session.shutdown()
    }

    func testRemovedEntityCannotSelectItsSameNamedNeighbour() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:sheep"); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let sheep = try WorldEntity.read(.list(type: 10,fixture.value.entities ?? []))
        editing.select(sheep[0]); await editing.waitForSelection()
        let instance = try XCTUnwrap(InspectedInstance(in: session))
        editing.brushModel.applyImmediately = true
        editing.deleteSelection(); await editing.waitForAction()
        editing.select(sheep[1]); await editing.waitForSelection()
        let camera = session.cameraPresentation,history = await editing.document.history()
        await session.activateInstance(instance,frame: true)?.value
        XCTAssertEqual(editing.selectedEntity,sheep[1])
        XCTAssertEqual(session.cameraPresentation,camera)
        XCTAssertTrue(session.framingMessage?.contains("no longer") == true)
        let after = await editing.document.history()
        XCTAssertEqual(after,history)
        await session.shutdown()
    }

    func testReplacedBlockAndClosedSourceReportTheirReasonsWithoutChoosingAnotherTarget() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); await editing.waitForSelection()
        let instance = try XCTUnwrap(InspectedInstance(in: session))
        editing.perform { document,id in try await document.fill(.init(point,point),with: .air,id: id) }
        await editing.waitForAction()
        let other = BlockPosition(x: 3,y: 0,z: 3)
        editing.choose(other,extending: false)
        let camera = session.cameraPresentation
        await session.activateInstance(instance,frame: true)?.value
        XCTAssertEqual(editing.selection?.lower,other)
        XCTAssertEqual(session.cameraPresentation,camera)
        XCTAssertTrue(session.framingMessage?.contains("has changed") == true)
        let file = fixture.root.appendingPathComponent("other.nbt")
        try StructureFormat.write(fixture.value,to: file)
        session.open(file,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        let current = session.cameraPresentation,currentSelection = session.editing?.selectionRequest
        await session.activateInstance(instance,frame: true)?.value
        XCTAssertEqual(session.cameraPresentation,current)
        XCTAssertTrue(session.framingMessage?.contains("no longer open") == true)
        XCTAssertEqual(session.editing?.selectionRequest,currentSelection)
        await session.shutdown()
    }

    func testNewSelectionNavigationAndCameraRejectPendingInstanceActions() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let entity = try XCTUnwrap(WorldEntity.read(.list(type: 10,fixture.value.entities ?? [])).first)
        for change in 0..<3 {
            session.showScene(); editing.select(entity); await editing.waitForSelection()
            let instance = try XCTUnwrap(InspectedInstance(in: session)),camera = session.cameraPresentation
            let pending = session.activateInstance(instance,frame: true)
            switch change {
            case 0: editing.choose(.init(x: 9,y: 0,z: 4),extending: false)
            case 1: session.openTools(.wiki)
            default: session.camera.position += SIMD3(10,4,-3)
            }
            let expectedSelection = editing.selectionRequest,expectedCamera = session.cameraPresentation,navigation = session.workspaceRevision
            await pending?.value
            XCTAssertEqual(editing.selectionRequest,expectedSelection)
            XCTAssertEqual(session.cameraPresentation,expectedCamera)
            XCTAssertEqual(session.workspaceRevision,navigation)
            if change != 2 { XCTAssertEqual(session.cameraPresentation,camera) }
        }
        await session.shutdown()
    }

    func testIsolateReferenceResumesItsLocalDocumentAndPreservesBothUnsavedSources() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session,parent = try XCTUnwrap(root.editing)
        try await root.workshop.create(fixture.value,to: fixture.root.appendingPathComponent("Unsaved.nbt"),newStructure: true)
        let source = try XCTUnwrap(root.workshop.activeEditor),editing = try XCTUnwrap(source.editing)
        editing.select(.init(.zero,.init(x: 7,y: 2,z: 7)))
        source.isolateSelection(); await root.workshop.waitUntilReady()
        let isolate = try XCTUnwrap(root.workshop.activeEditor),copy = try XCTUnwrap(isolate.editing)
        copy.choose(.init(x: 2,y: 0,z: 2),extending: false); await copy.waitForSelection()
        let instance = try XCTUnwrap(InspectedInstance(in: isolate)),camera = isolate.cameraPresentation
        let parentHistory = await parent.document.history(),sourceHistory = await editing.document.history(),copyHistory = await copy.document.history()
        isolate.showWorld(); source.showWorld()
        XCTAssertNil(root.workshop.activeEditor)
        await root.activateInstance(instance,frame: false)?.value
        XCTAssertTrue(root.workshop.activeEditor === isolate)
        XCTAssertEqual(copy.selection?.lower,BlockPosition(x: 2,y: 0,z: 2))
        XCTAssertEqual(isolate.cameraPresentation,camera)
        let afterParent = await parent.document.history(),afterSource = await editing.document.history(),afterCopy = await copy.document.history()
        XCTAssertEqual(afterParent,parentHistory); XCTAssertEqual(afterSource,sourceHistory); XCTAssertEqual(afterCopy,copyHistory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(editing.structure).file.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: try XCTUnwrap(copy.structure).file.path))
        await root.shutdown()
    }

    func testJigsawPartReferenceResumesItsPartWithoutChangingTheProject() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let root = fixture.session,project = root.application.jigsaw
        project.createExample(id: "demo:main"); await project.waitUntilIdle()
        root.editJigsawPart("demo:start"); await root.application.jigsawCommandTask?.value
        let child = try XCTUnwrap(root.workshop.activeEditor),editing = try XCTUnwrap(child.editing)
        editing.selectDocument(); await editing.waitForSelection()
        let instance = try XCTUnwrap(InspectedInstance(in: child)),bounds = editing.selection,camera = child.cameraPresentation
        let projectBefore = project.project
        child.showWorld(); root.workshop.returnToDocument()
        await root.activateInstance(instance,frame: false)?.value
        XCTAssertTrue(root.workshop.activeEditor === child)
        XCTAssertEqual(child.jigsawPartID,"demo:start")
        XCTAssertEqual(editing.selection,bounds)
        XCTAssertEqual(child.cameraPresentation,camera)
        XCTAssertEqual(project.project,projectBefore)
        await root.shutdown()
    }

    func testDimensionAddressAndSavedPlayerSelectionKeepTheirActualSource() async throws {
        let world = try makeTestWorld(); defer { try? FileManager.default.removeItem(at: world) }
        let metadata: NBT = .compound(["Data":.compound(["DataVersion":.int(3955)])])
        try Deflater.encode(NBTWriter.encode(metadata),gzip: true).write(to: world.appendingPathComponent("level.dat"))
        let session = DocumentSession(options: try LaunchOptions(["--no-cache"]))
        session.open(world,preparedMaterials: try TestResources.materials()); await session.waitForOpening()
        let editing = try XCTUnwrap(session.editing)
        XCTAssertEqual(session.dimensionID,"minecraft:overworld")
        editing.choose(.init(x: 10,y: 4,z: 4),extending: false); await editing.waitForSelection()
        let block = try XCTUnwrap(InspectedInstance(in: session))
        let data: NBT = .compound(["Dimension":.string("minecraft:overworld"),"Pos":.list(type: 6,[.double(4.5),.double(20),.double(4.5)])])
        let player = PlayerData(id: "instance-player",name: "Saved Player",file: world.appendingPathComponent("player.dat"),world: world,
            nested: false,root: data,player: data,digest: Data(),dataVersion: 3955)
        let profile = try XCTUnwrap(InspectedInstance(in: session,player: player)),camera = session.cameraPresentation
        await session.activateInstance(profile,frame: false)?.value
        XCTAssertEqual(session.scenePlayer.selected?.id,player.id)
        XCTAssertEqual(session.cameraPresentation,camera)
        let unframed = session.camera
        session.frameSelection(); await session.waitForFraming()
        let framed = session.cameraPresentation
        session.camera = unframed
        await session.activateInstance(profile,frame: true)?.value
        XCTAssertEqual(session.cameraPresentation,framed)
        session.camera = unframed
        session.frameSelection(); session.scenePlayer.clear()
        await session.waitForFraming()
        XCTAssertEqual(session.cameraPresentation,CameraPresentation(unframed))
        let nether = world.appendingPathComponent("DIM-1")
        try FileManager.default.createDirectory(at: nether,withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: world.appendingPathComponent("region"),to: nether.appendingPathComponent("region"))
        session.open(nether,preparedMaterials: editing.exportMaterials); await session.waitForOpening()
        XCTAssertEqual(session.dimensionID,"minecraft:the_nether")
        let changedCamera = session.cameraPresentation
        await session.activateInstance(block,frame: true)?.value
        XCTAssertNil(session.editing?.selection)
        XCTAssertEqual(session.cameraPresentation,changedCamera)
        XCTAssertTrue(session.framingMessage?.contains("no longer open") == true)
        let otherDimensionProfile = try XCTUnwrap(InspectedInstance(in: session,player: player))
        await session.activateInstance(otherDimensionProfile,frame: false)?.value
        XCTAssertEqual(session.dimensionID,"minecraft:the_nether")
        XCTAssertEqual(session.cameraPresentation,changedCamera)
        XCTAssertTrue(session.framingMessage?.contains("Double-click") == true)
        await session.activateInstance(otherDimensionProfile,frame: true)?.value
        XCTAssertEqual(session.dimensionID,player.dimension)
        XCTAssertEqual(session.scenePlayer.selected?.id,player.id)
        XCTAssertTrue(session.cursorMode)
        let status = await session.editing?.document.status()
        XCTAssertEqual(status?.isDirty,false)
        await session.shutdown()
    }

    private func descendants(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func mouse(_ type: NSEvent.EventType,at point: NSPoint,count: Int) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type,location: point,modifierFlags: [],timestamp: Double(count),windowNumber: 0,context: nil,eventNumber: count,clickCount: count,pressure: 1))
    }
}
