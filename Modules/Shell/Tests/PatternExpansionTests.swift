import Editing
import Document
import Formats
import Voxel
import Meshing
import Rendering
import WorldModel
import AppKit
import XCTest
import simd
import RenderStyle
import Synchronization
import TestSupport
@testable import Shell

@MainActor final class PatternExpansionTests: XCTestCase {
    func testRepeatedGrassExpansionAndMoveKeepUniqueSurfacesAndUnchangedNeighbourTerrain() async throws {
        let materials = try TestResources.java1211Materials(),grass = try BlockCatalog.resolve("grass_block"),dirt = try BlockCatalog.resolve("dirt")
        let light = Dictionary(uniqueKeysWithValues: (4...6).map { ($0,SavedLightSection(sky: Data(repeating: 255,count: 2048),block: Data(repeating: 0,count: 2048))) })
        var columns: [ColumnAddress:ChunkColumn] = [:]
        for z in -1...1 { for x in -1...6 {
            let address = ColumnAddress(x: x,z: z)
            var floor = [UInt16](repeating: 0,count: 4096),surface = floor
            for index in 3840..<4096 { floor[index] = 1 }
            if z == 0,x == 0 || x == 5 { for z in 2...3 { for x in 0..<16 { surface[x+z*16] = 2 } } }
            columns[address] = ChunkColumn(address: address,dataVersion: 3955,sections: [
                4:SectionPage(y: 4,palette: [.air,dirt,grass],indices: floor),
                5:SectionPage(y: 5,palette: [.air,dirt,grass],indices: surface)
            ],sourceBytes: 1,fingerprint: 1,light: light)
        } }
        let original = columns,healthy = ColumnAddress(x: 5,z: 0)
        let document = WorldDocument(world: URL(fileURLWithPath: "/in-memory/"+UUID().uuidString)) { address in
            original[address].map { DocumentSource(column: $0,digest: Data([1])) }
        }
        let shown = Mutex<PreviewGeometry?>(nil)
        let editing = EditingSession(document: document,showPreview: { geometry in shown.withLock { $0 = geometry }; return nil }) { _ in }
        editing.exportMaterials = materials; editing.setApplyImmediately(false)
        let source = BlockSelection(.init(x: 0,y: 80,z: 2),.init(x: 15,y: 80,z: 3))
        let healthyColumn = try XCTUnwrap(original[healthy])
        let initialHealthy = TerrainMesher.build(healthyColumn,neighbors: original,materials: materials,merge: false)
        func check(_ geometry: PreviewGeometry) {
            var seen = Set<[UInt32]>()
            XCTAssertTrue(geometry.vertices.contains { UInt32($0.texture.w) & RenderPreviewOverlay != 0 })
            for start in stride(from: 0,to: geometry.vertices.count,by: 6) {
                let face = geometry.vertices[start..<start+6],first = geometry.vertices[start]
                let points = Set(face.map { [$0.position.x.bitPattern,$0.position.y.bitPattern,$0.position.z.bitPattern] })
                let a = first.position,b = geometry.vertices[start+1].position,c = geometry.vertices[start+2].position
                let normal = simd_cross(SIMD3(b.x-a.x,b.y-a.y,b.z-a.z),SIMD3(c.x-a.x,c.y-a.y,c.z-a.z))
                let facing: [UInt32] = (0..<3).map { normal[$0] < 0 ? 0 : normal[$0] > 0 ? 2 : 1 }
                let key = [first.texture.z.bitPattern,UInt32(first.texture.w) & RenderPreviewOverlay]
                    + facing + points.sorted { $0.lexicographicallyPrecedes($1) }.flatMap { $0 }
                XCTAssertTrue(seen.insert(key).inserted,"Duplicate coplanar grass surface")
            }
        }
        var accepted = 0
        for (distance,cancel) in [(16,false),(32,true),(32,false)] {
            editing.select(source)
            let before = await document.snapshot().stateDigest
            editing.blockTransform.expand(along: .x,by: distance,in: editing)
            editing.blockTransform.finish(in: editing,immediately: false)
            await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
            check(try XCTUnwrap(shown.withLock { $0 },editing.previewFailure ?? "Missing grass expansion preview"))
            let untouched = await document.snapshot().stateDigest
            XCTAssertEqual(untouched,before)
            if cancel { editing.cancel() }
            else { editing.apply(); accepted += 1 }
            await editing.waitForAction(); await editing.previewWork.wait()
            let history = await document.history()
            XCTAssertEqual(history.cursor,accepted)
            XCTAssertNil(editing.preview)
            XCTAssertFalse(editing.keepPlacing)
        }
        let point = BlockPosition(x: 4,y: 80,z: 2),target = point+SIMD3(0,2,0)
        let beforeMove = await document.snapshot().stateDigest
        for cancel in [true,false] {
            editing.select(BlockSelection(point,point))
            editing.blockTransform.move(target,in: editing); editing.blockTransform.finish(in: editing,immediately: false)
            await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
            check(try XCTUnwrap(shown.withLock { $0 },editing.previewFailure ?? "Missing grass move preview"))
            let untouched = await document.snapshot().stateDigest
            XCTAssertEqual(untouched,beforeMove)
            if cancel { editing.cancel() } else { editing.apply() }
            await editing.waitForAction(); await editing.previewWork.wait()
        }
        let moved = await document.snapshot().stateDigest,history = await document.history()
        XCTAssertEqual(history.entries.count,3)
        let sourceCell = try await document.readSelection(BlockSelection(point,point)),destination = try await document.readSelection(BlockSelection(target,target))
        XCTAssertEqual(sourceCell.state(.zero),.air); XCTAssertEqual(destination.state(.zero),grass)
        editing.undo(); await editing.waitForAction()
        let undone = await document.snapshot().stateDigest
        XCTAssertEqual(undone,beforeMove)
        editing.redo(); await editing.waitForAction()
        let redone = await document.snapshot().stateDigest
        XCTAssertEqual(redone,moved)
        let loaded = try await document.column(healthy)
        let intact = try XCTUnwrap(loaded)
        XCTAssertEqual(intact,healthyColumn)
        let finalHealthy = TerrainMesher.build(intact,neighbors: original,materials: materials,merge: false)
        func words(_ quads: [TerrainQuad]) -> [[UInt32]] { quads.map { [$0.position,$0.surface,$0.tint,$0.shape,$0.light] } }
        XCTAssertEqual(words(finalHealthy.opaque),words(initialHealthy.opaque))
        XCTAssertEqual(words(finalHealthy.overlays),words(initialHealthy.overlays))
        await editing.finish()
    }

    func testSignedPatternStepsKeepTheOriginalAndTypedBlockData() throws {
        let chest = BlockEntity(position: .zero,data: .compound(["id":.string("minecraft:chest"),"Custom":.long(9),"Flag":.byte(1),"Items":.list(type: 10,[])]))
        let clipboard = BlockClipboard(dataVersion: 3955,size: SIMD3(2,1,3),palette: [.air,BlockState(name: "minecraft:chest",properties: [:])],indices: [1,0,0,0,0,0],objects: [chest])
        let origin = BlockPosition(x: -17,y: -3,z: -33),selection = clipboard.selection(at: origin)
        let source = PlacementPlan(clipboard: clipboard,origin: origin,source: SelectionRequest(selection: selection))
        for axis in BlockAxis.allCases { for sign in [-1,1] {
            let stride = clipboard.size[axis.index]
            let plan = try XCTUnwrap(PatternExpansion.placement(from: source,along: axis,by: sign*stride*3))
            XCTAssertNil(plan.source); XCTAssertEqual(plan.label,"Expand"); XCTAssertEqual(plan.repeatCount,3)
            XCTAssertEqual(plan.step[axis.index],sign*stride)
            XCTAssertEqual(plan.clipboard.objects,[chest]); XCTAssertEqual(plan.clipboard.indices,clipboard.indices)
            let edits = try plan.edits()
            XCTAssertEqual(edits.count,3)
            for (index,edit) in edits.enumerated() {
                XCTAssertFalse(edit.removeEntities); XCTAssertFalse(edit.preserveEntityIDs)
                XCTAssertFalse(edit.selection.lower == selection.lower)
                XCTAssertEqual(edit.selection.lower,origin+(plan.step &* SIMD3(repeating: index+1)))
                XCTAssertEqual(edit.clipboard?.objects.first?.data["Custom"],.long(9))
            }
            if stride > 1 { XCTAssertNil(try PatternExpansion.placement(from: source,along: axis,by: sign*(stride-1))) }
        } }
        XCTAssertNil(try PatternExpansion.placement(from: source,along: .x,by: 0))
        XCTAssertEqual(source.source?.selection,selection)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source,along: .x,by: 130))
        XCTAssertThrowsError(try PatternExpansion.placement(from: source,along: .x,by: 513))
    }

    func testObjectAndEffectLimitsCountPassengersAndRejectPlayers() throws {
        let passenger = entity("minecraft:parrot",uuid: 2)
        guard case .compound(var root) = entity("minecraft:cow",uuid: 1) else { return XCTFail("Expected entity compound") }
        root["Passengers"] = .list(type: 10,[passenger])
        let source = objectPlan([.compound(root)])
        XCTAssertEqual(try PatternExpansion.placement(from: source,along: .x,by: 32)?.repeatCount,32)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source,along: .x,by: 33))
        let cloud = objectPlan([entity("minecraft:area_effect_cloud",uuid: 3)])
        let stride = 6
        XCTAssertEqual(try PatternExpansion.placement(from: cloud,along: .x,by: stride*16)?.repeatCount,16)
        XCTAssertThrowsError(try PatternExpansion.placement(from: cloud,along: .x,by: stride*17))
        XCTAssertThrowsError(try PatternExpansion.placement(from: objectPlan([entity("minecraft:player",uuid: 4)]),along: .x,by: 1))
    }

    func testLargePatternsUseTheirWholeSizeAndKeepTheExistingColumnBudget() throws {
        let value = BlockClipboard(dataVersion: 3955,size: SIMD3(1024,1,1),palette: [BlockState(name: "minecraft:stone",properties: [:])],indices: [UInt32](repeating: 0,count: 1024),objects: [])
        let source = PlacementPlan(clipboard: value,origin: .zero)
        XCTAssertNil(try PatternExpansion.placement(from: source,along: .x,by: 1023))
        let one = try XCTUnwrap(PatternExpansion.placement(from: source,along: .x,by: 1024))
        XCTAssertEqual(one.step,SIMD3(1024,0,0)); XCTAssertEqual(one.repeatCount,1)
        XCTAssertEqual(try PatternExpansion.placement(from: source,along: .x,by: -2048)?.repeatCount,2)
        XCTAssertThrowsError(try PatternExpansion.placement(from: source,along: .x,by: 3072))
    }

    func testSingleChestExpandsAlongEverySignedAxisWithOneUndoRedo() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        let bytes = try Data(contentsOf: fixture.file)
        for axis in BlockAxis.allCases { for sign in [-1,1] {
            editing.choose(point,extending: false); editing.setApplyImmediately(false)
            let before = await editing.document.snapshot().stateDigest
            editing.blockTransform.expand(along: axis,by: sign*3,in: editing)
            editing.blockTransform.finish(in: editing,immediately: false)
            await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
            let plan = try XCTUnwrap(editing.preview?.placement,editing.statusModel.message)
            XCTAssertEqual(plan.repeatCount,3); XCTAssertNil(plan.source); XCTAssertNotNil(editing.presentedPreview?.render)
            let untouched = await editing.document.snapshot().stateDigest
            XCTAssertEqual(untouched,before)
            editing.apply(); await editing.waitForAction()
            XCTAssertEqual(editing.statusModel.history.entries.count,1)
            XCTAssertEqual(editing.statusModel.history.entries.first?.label,"Expand")
            for index in 0...3 {
                var offset = SIMD3<Int>.zero; offset[axis.index] = sign*index
                let location = point+offset
                let copied = try await editing.document.readSelection(SelectionRequest(selection: BlockSelection(location,location)))
                XCTAssertEqual(copied.value.palette.compactMap { $0.isAir ? nil : $0.name },["minecraft:chest"])
                XCTAssertEqual(copied.value.objects.first?.data["CustomChest"],.long(99))
                XCTAssertEqual(copied.value.objects.first?.data["Items"],.list(type: 10,[]))
            }
            let accepted = await editing.document.snapshot().stateDigest
            editing.undo(); await editing.waitForAction()
            let undone = await editing.document.snapshot().stateDigest
            XCTAssertEqual(undone,before)
            editing.redo(); await editing.waitForAction()
            let redone = await editing.document.snapshot().stateDigest
            XCTAssertEqual(redone,accepted)
            editing.undo(); await editing.waitForAction()
            XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        } }
        await fixture.session.shutdown()
    }

    func testEntityCopiesKeepTypedDataAndUniqueStableUUIDs() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let column = try await editing.document.column(.init(x: 0,z: 0))
        let original = try XCTUnwrap(column?.entities.first)
        editing.select(original)
        editing.blockTransform.expand(along: .x,by: -3,in: editing)
        editing.blockTransform.finish(in: editing,immediately: true)
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        XCTAssertNil(editing.preview)
        let addresses = [ColumnAddress(x: -1,z: 0),.init(x: 0,z: 0)]
        var copies: [WorldEntity] = []
        for address in addresses { copies += try await editing.document.column(address)?.entities ?? [] }
        XCTAssertEqual(copies.count,5)
        XCTAssertEqual(Set(copies.compactMap { EntityIdentity($0.data) }).count,5)
        XCTAssertTrue(copies.allSatisfy { $0.data["CustomCow"] == .long(42) })
        XCTAssertTrue(copies.contains(original))
        let accepted = await editing.document.snapshot().stateDigest
        editing.undo(); await editing.waitForAction()
        let restored = try await editing.document.column(.init(x: 0,z: 0))
        XCTAssertEqual(restored?.entities.map(\.data),fixture.value.entities)
        editing.redo(); await editing.waitForAction()
        let redone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(redone,accepted)
        await fixture.session.shutdown()
    }

    func testExpansionCanReturnToZeroAndReverseBeforeItsOnlyCommit() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing),point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.expand(along: .x,by: 3,in: editing)
        await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
        XCTAssertEqual(editing.preview?.placement?.repeatCount,3)
        editing.blockTransform.expand(along: .x,by: 0,in: editing)
        await editing.blockTransform.waitUntilIdle(); await editing.previewWork.wait()
        XCTAssertNil(editing.preview)
        let zero = await editing.document.snapshot().stateDigest
        XCTAssertEqual(zero,before)
        editing.blockTransform.expand(along: .x,by: -3,in: editing)
        editing.blockTransform.finish(in: editing,immediately: true)
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.count,1)
        XCTAssertEqual(editing.statusModel.history.entries.first?.label,"Expand")
        editing.undo(); await editing.waitForAction()
        let undone = await editing.document.snapshot().stateDigest
        XCTAssertEqual(undone,before)
        await fixture.session.shutdown()
    }

    func testPassengerCopiesKeepForeignTypesAndEnforceTheWholeObjectBudget() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        guard case .compound(var root) = entity("minecraft:cow",uuid: 1) else { return XCTFail("Expected entity compound") }
        root["Passengers"] = .list(type: 10,[entity("minecraft:parrot",uuid: 2)])
        root["Foreign"] = .compound(["Byte":.byte(-7),"Longs":.longs([1,UInt64.max]),"Float":.float(0.125)])
        var value = fixture.value; value.entities = [.compound(root)]
        try StructureFormat.write(value,to: fixture.file)
        await fixture.open()
        let editing = try XCTUnwrap(fixture.session.editing)
        let sourceColumn = try await editing.document.column(.init(x: 0,z: 0))
        let source = try XCTUnwrap(sourceColumn?.entities.first { $0.id == "minecraft:cow" })
        editing.select(source)
        let before = await editing.document.snapshot().stateDigest
        editing.blockTransform.expand(along: .x,by: 33,in: editing)
        editing.blockTransform.finish(in: editing,immediately: true)
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        let refused = await editing.document.snapshot().stateDigest
        XCTAssertEqual(refused,before); XCTAssertNil(editing.preview)
        XCTAssertTrue(editing.statusModel.message.contains("64 new objects"))
        editing.blockTransform.expand(along: .x,by: 2,in: editing)
        editing.blockTransform.finish(in: editing,immediately: true)
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        let column = try await editing.document.column(.init(x: 0,z: 0))
        let entities = try XCTUnwrap(column?.entities)
        XCTAssertEqual(entities.count,6)
        XCTAssertEqual(Set(entities.compactMap { EntityIdentity($0.data) }).count,6)
        let cows = entities.filter { $0.id == "minecraft:cow" }
        XCTAssertEqual(cows.count,3)
        for cow in cows {
            XCTAssertEqual(cow.data["Foreign"],root["Foreign"])
            XCTAssertEqual(cow.data["Passengers"]?.items.count,1)
            XCTAssertEqual(cow.data["Passengers"]?.items.first?["Custom"],.long(7))
        }
        XCTAssertTrue(entities.contains(source))
        try await editing.saveAccepted(refreshView: false)
        let reopened = try StructureFormat.read(fixture.file)
        let saved = try WorldEntity.read(.list(type: 10,reopened.entities ?? []),dataVersion: reopened.dataVersion)
        XCTAssertEqual(saved.count,6)
        XCTAssertEqual(Set(saved.compactMap { EntityIdentity($0.data) }).count,6)
        for cow in saved where cow.id == "minecraft:cow" { XCTAssertEqual(cow.data["Foreign"],root["Foreign"]) }
        await fixture.session.shutdown()
    }

    func testCirclesStaySeparateFromRotationAcrossCameraOctants() throws {
        let center = SIMD3<Double>(repeating: 0.5)
        for x in -1...1 { for y in -1...1 { for z in -1...1 where x != 0 || y != 0 || z != 0 {
            let toward = simd_normalize(SIMD3<Double>(Double(x)+(x == 0 && z == 0 ? 0.001 : 0),Double(y),Double(z)))
            for parallel in [false,true] {
                let view = PlacementGizmo(frame: CGRect(x: 0,y: 0,width: 800,height: 600))
                let camera = CameraSnapshot(position: center+toward*30,forward: -SIMD3<Float>(toward),aspect: 4/3,inputAt: nil,orthographicSpan: parallel ? 30 : nil)
                view.update(camera: camera,selection: BlockSelection(.zero,.zero),canExpand: true)
                XCTAssertFalse(view.handles.isEmpty)
                for handle in view.handles {
                    let circle = try XCTUnwrap(handle.expansion)
                    XCTAssertEqual(hypot(circle.x-handle.end.x,circle.y-handle.end.y),GizmoMetrics.expansionRadius+4,accuracy: 0.001)
                    XCTAssertTrue(view.hitTest(circle) === view)
                    XCTAssertFalse(view.rotationControlBounds?.contains(circle) == true)
                    view.mouseMoved(with: try event(.mouseMoved,circle))
                    XCTAssertTrue(view.toolTip?.hasPrefix("Expand along "+["X","Y","Z"][handle.axis]) == true,"\(x),\(y),\(z) parallel=\(parallel) axis=\(handle.axis) point=\(circle) hint=\(view.toolTip ?? "nil")")
                    view.mouseDown(with: try event(.leftMouseDown,circle))
                    XCTAssertTrue(view.isExpanding)
                    view.cancelGesture()
                }
            }
        } } }
    }

    func testViewportCirclesAreVisiblePickableAndSeparateFromMoveArrows() async throws {
        let fixture = try EditorFeedbackFixture(); defer { fixture.remove() }
        await fixture.open()
        let session = fixture.session,editing = try XCTUnwrap(session.editing)
        let point = BlockPosition(x: 5,y: 1,z: 5)
        editing.choose(point,extending: false); editing.setApplyImmediately(true)
        session.input.prefersLook = false; session.input.active = true
        let viewport = MetalViewport(session: session)
        viewport.frame = CGRect(x: 0,y: 0,width: 1040,height: 650); viewport.layout()
        let camera = CameraSnapshot(position: SIMD3(14,12,-10),forward: simd_normalize(SIMD3<Float>(-8,-10,16)),aspect: 1.6,inputAt: nil,orthographicSpan: 18)
        viewport.updateGizmo(camera: camera)
        let view = viewport.gizmo
        XCTAssertEqual(view.handles.compactMap(\.expansion).count,3)
        for scale in [1,2] {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,pixelsWide: 1040*scale,pixelsHigh: 650*scale,bitsPerSample: 8,samplesPerPixel: 4,hasAlpha: true,isPlanar: false,colorSpaceName: .deviceRGB,bytesPerRow: 0,bitsPerPixel: 0))
            bitmap.size = view.bounds.size
            view.cacheDisplay(in: view.bounds,to: bitmap)
            for circle in view.handles.compactMap(\.expansion) {
                XCTAssertTrue(view.hitTest(circle) === view)
                XCTAssertFalse(view.rotationControlBounds?.insetBy(dx: -10,dy: -10).contains(circle) == true)
                let color = try XCTUnwrap(bitmap.colorAt(x: Int(circle.x*Double(scale)),y: 650*scale-Int(circle.y*Double(scale))-1))
                XCTAssertGreaterThan(color.alphaComponent,0.9)
            }
            if let directory = ProcessInfo.processInfo.environment["STRUCTURA_INTERFACE_SNAPSHOTS"] {
                try XCTUnwrap(bitmap.representation(using: .png,properties: [:])).write(to: URL(fileURLWithPath: directory).appendingPathComponent("expand-xyz-\(scale)x.png"))
            }
        }
        let handle = try XCTUnwrap(view.handles.first { $0.axis == 0 }),circle = try XCTUnwrap(handle.expansion)
        let projection = try XCTUnwrap(view.projection)
        let anchor = (try XCTUnwrap(view.bodyBox).lower+point.vector+SIMD3(repeating: 1))/2
        let a = try XCTUnwrap(projection.project(anchor)),b = try XCTUnwrap(projection.project(anchor+SIMD3(3,0,0)))
        let end = CGPoint(x: circle.x+b.x-a.x,y: circle.y+b.y-a.y)
        view.mouseDown(with: try event(.leftMouseDown,circle)); XCTAssertTrue(view.isExpanding)
        view.mouseUp(with: try event(.leftMouseUp,end))
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.first?.label,"Expand")
        editing.undo(); await editing.waitForAction(); editing.choose(point,extending: false)
        viewport.updateGizmo(camera: camera)
        let arrow = try XCTUnwrap(view.handles.first { $0.axis == 0 })
        let shaft = CGPoint(x: arrow.start.x+(arrow.end.x-arrow.start.x)*0.75,y: arrow.start.y+(arrow.end.y-arrow.start.y)*0.75)
        view.mouseDown(with: try event(.leftMouseDown,shaft)); XCTAssertFalse(view.isExpanding)
        view.mouseUp(with: try event(.leftMouseUp,CGPoint(x: shaft.x+b.x-a.x,y: shaft.y+b.y-a.y)))
        await editing.blockTransform.waitUntilIdle(); await editing.waitForAction()
        XCTAssertEqual(editing.statusModel.history.entries.first?.label,"Move")
        editing.undo(); await editing.waitForAction()
        let player = try XCTUnwrap(WorldEntity.read(.list(type: 10,[entity("minecraft:player",uuid: 3)])).first)
        editing.select(player)
        viewport.updateGizmo(camera: camera)
        XCTAssertTrue(viewport.gizmo.handles.allSatisfy { $0.expansion == nil })
        await session.shutdown()
    }

    func testCircleCancellationRejectsLateRelease() throws {
        let view = PlacementGizmo(frame: CGRect(x: 0,y: 0,width: 800,height: 600))
        let camera = CameraSnapshot(position: SIMD3(10,10,-10),forward: simd_normalize(SIMD3<Float>(-10,-10,10)),aspect: 4/3,inputAt: nil,orthographicSpan: 20)
        view.update(camera: camera,selection: BlockSelection(.zero,.zero),canExpand: true)
        let circle = try XCTUnwrap(view.handles.first?.expansion)
        var finishes = 0,expansions = 0
        view.finished = { finishes += 1 }; view.expand = { _,_ in expansions += 1 }
        view.mouseDown(with: try event(.leftMouseDown,circle)); XCTAssertTrue(view.isExpanding)
        XCTAssertTrue(view.cancelGesture())
        view.mouseUp(with: try event(.leftMouseUp,CGPoint(x: circle.x+90,y: circle.y)))
        XCTAssertEqual(finishes,0); XCTAssertEqual(expansions,0)
    }

    private func objectPlan(_ nodes: [NBT]) -> PlacementPlan {
        PlacementPlan(clipboard: BlockClipboard(dataVersion: 3955,size: SIMD3(repeating: 1),palette: [.air],indices: [BlockClipboard.omitted],objects: [],entities: nodes,entityScope: .entity),origin: .zero,blocks: false)
    }
    private func entity(_ identifier: String,uuid: Int32) -> NBT {
        .compound(["id":.string(identifier),"UUID":.ints([1,2,3,uuid]),"Pos":.list(type: 6,[.double(0.5),.double(0),.double(0.5)]),"Custom":.long(7)])
    }
    private func event(_ type: NSEvent.EventType,_ point: CGPoint) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type,location: point,modifierFlags: [],timestamp: 1,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 1,pressure: 0))
    }
}
