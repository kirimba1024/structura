import Analysis
import AppKit
import Assets
import Document
import Editing
import Formats
import Meshing
import TestSupport
import Voxel
import WorldModel
import XCTest
@testable import Shell

@MainActor final class IsolateMarkerTests: XCTestCase {
    func testAllSixDirectionsKeepTheDrawnSelectedUUIDUnderTheSameHitTestThroughPanAndZoom() throws {
        let materials = try TestResources.java1211Materials(),origin = BlockPosition(x: -14,y: -3,z: 24)
        let value = room(),saved = value.entities
        let sheet = try SelectionProjections.render(value,origin: origin,materials: materials,coloring: .blocks,layers: [],scope: .structure)
        let selected = try XCTUnwrap(sheet.entities.last?.entity)
        XCTAssertEqual(sheet.entities.count,2); XCTAssertEqual(sheet.icons.count,1)
        XCTAssertEqual(sheet.views.map(\.geometry.projection),SelectionProjections.order)
        let expected: [MapProjection:SIMD2<Double>] = [.top:SIMD2(4.5/8,4.5/8),.bottom:SIMD2(4.5/8,4.5/8),
            .north:SIMD2(4.5/8,2.5/6),.south:SIMD2(3.5/8,2.5/6),.east:SIMD2(4.5/8,2.5/6),.west:SIMD2(3.5/8,2.5/6)]
        for (index,view) in sheet.views.enumerated() { for zoom in [1.0,2,4] {
            let canvas = try canvas(sheet,index: index)
            canvas.selected = selected
            canvas.viewport.magnify(by: zoom,image: SIMD2(view.pixelWidth,view.pixelHeight),in: SIMD2(320,240))
            canvas.viewport.pan(by: SIMD2(9,-7),image: SIMD2(view.pixelWidth,view.pixelHeight),in: SIMD2(320,240))
            let marker = try XCTUnwrap(canvas.visibleMarkers.first)
            XCTAssertEqual(marker.entity.entity,selected); XCTAssertEqual(canvas.visibleMarkers.count,1)
            XCTAssertEqual(MapMarkerLayout.hit(marker.point,markers: canvas.visibleMarkers,icons: true)?.entity,selected)
            let rect = canvas.viewport.imageRect(image: SIMD2(view.pixelWidth,view.pixelHeight),in: SIMD2(320,240))
            let unit = (SIMD2(Double(marker.point.x),Double(marker.point.y))-rect.origin)/rect.size
            let target = try XCTUnwrap(expected[view.geometry.projection])
            XCTAssertEqual(unit.x,target.x,accuracy: 0.000001)
            XCTAssertEqual(unit.y,target.y,accuracy: 0.000001)
            let key = try XCTUnwrap(marker.entity.icon)
            XCTAssertEqual(sheet.icons[key],EntityIcons.icon(selected,models: try XCTUnwrap(materials.objects)))
        } }
        XCTAssertEqual(value.entities,saved)
    }

    func testChangingSavedPoseChangesMarkerDataWhileTheBlockRasterAndDepthStayIndependent() throws {
        let materials = try TestResources.java1211Materials(),before = room()
        var after = before
        guard case .compound(var fields)? = after.entities?.first else { return XCTFail("Expected a saved entity") }
        fields["Rotation"] = .list(type: 5,[.float(90),.float(-20)])
        after.entities?[0] = .compound(fields)
        let first = try SelectionProjections.render(before,origin: .zero,materials: materials,coloring: .blocks,layers: [],scope: .structure)
        let second = try SelectionProjections.render(after,origin: .zero,materials: materials,coloring: .blocks,layers: [],scope: .structure)
        XCTAssertEqual(first.views.map(\.pixels),second.views.map(\.pixels))
        XCTAssertEqual(first.views.map(\.depths),second.views.map(\.depths))
        XCTAssertNotEqual(first.entities.first?.entity?.data,second.entities.first?.entity?.data)
        XCTAssertEqual(first.entities.first?.entity?.data["Foreign"],.long(99))
        XCTAssertEqual(second.entities.first?.entity?.data["Health"],.float(10))
    }

    func testClickDragExpandAndAnUpdatedPayloadCannotSelectAnOldUUID() throws {
        let sheet = try SelectionProjections.render(room(),origin: .zero,materials: TestResources.java1211Materials(),coloring: .blocks,layers: [],scope: .structure)
        let canvas = try canvas(sheet,index: 0)
        var chosen: [MapEntity] = [],expanded = 0
        canvas.select = { chosen.append($0) }; canvas.expand = { expanded += 1 }
        let marker = try XCTUnwrap(canvas.visibleMarkers.first),point = marker.point
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas))
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas))
        XCTAssertEqual(chosen.count,1); XCTAssertEqual(chosen.first?.entity,marker.entity.entity)
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas))
        canvas.mouseDragged(with: try event(.leftMouseDragged,at: CGPoint(x: point.x+8,y: point.y),in: canvas))
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas))
        XCTAssertEqual(chosen.count,1)
        canvas.viewport.fit()
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas,clicks: 2))
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas,clicks: 2))
        XCTAssertEqual(expanded,1); XCTAssertEqual(chosen.count,1)
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas))
        let old = try XCTUnwrap(marker.entity.entity)
        guard case .compound(var fields) = old.data else { return XCTFail("Expected entity data") }
        fields["UUID"] = .ints([9,9,9,9])
        let changed = WorldEntity(id: old.id,position: old.position,yaw: old.yaw,data: .compound(fields))
        canvas.entities = [MapEntity(name: "Cow",position: marker.entity.position,entity: changed)]
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas))
        XCTAssertEqual(chosen.count,1)
        canvas.entities = sheet.entities
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas))
        canvas.canSelect = false
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas))
        XCTAssertEqual(chosen.count,1)
        canvas.canSelect = true
        canvas.mouseDown(with: try event(.leftMouseDown,at: point,in: canvas))
        let view = sheet.views[0]
        canvas.image = PixelImage.rgba(Data(view.pixels),width: view.pixelWidth,height: view.pixelHeight)
        canvas.mouseUp(with: try event(.leftMouseUp,at: point,in: canvas))
        XCTAssertEqual(chosen.count,1)
    }

    func testMarkerSelectionUsesTheChildDocumentWithoutChangingHistoryOrItsSourceAndPendingResultsCannotBePicked() async throws {
        let fixture = try EditorFeedbackFixture(entityID: "minecraft:cow"); defer { fixture.remove() }
        var value = fixture.value
        guard case .compound(var fields)? = value.entities?.first else { return XCTFail("Expected a saved creature") }
        fields["UUID"] = .ints([4,3,2,1]); fields["id"] = .string("minecraft:goat")
        value.entities?.append(.compound(fields))
        try StructureFormat.write(value,to: fixture.file)
        let bytes = try Data(contentsOf: fixture.file)
        await fixture.open()
        let parent = fixture.session,source = try XCTUnwrap(parent.editing)
        let revision = await source.document.revision,history = await source.document.history()
        source.select(.init(.zero,.init(x: 15,y: 3,z: 7)))
        parent.isolateSelection(); await parent.workshop.waitUntilReady()
        let child = try XCTUnwrap(parent.workshop.activeEditor),editing = try XCTUnwrap(child.editing)
        let projections = try XCTUnwrap(editing.roomProjectionSession())
        projections.shown = true; await projections.waitUntilIdle()
        XCTAssertTrue(projections.markersAreCurrent)
        let snapshot = try XCTUnwrap(projections.sheet?.id)
        let marker = try XCTUnwrap(projections.sheet?.entities.last),expected = try XCTUnwrap(marker.entity)
        child.selectMapEntity(marker); await editing.waitForSelection()
        XCTAssertEqual(editing.selectedEntity,expected)
        XCTAssertEqual(projections.requestedBounds,editing.documentBounds)
        XCTAssertTrue(editing.statusModel.history.entries.isEmpty)
        XCTAssertFalse(child.maps.shown)
        projections.layers = [.ground]
        XCTAssertFalse(projections.markersAreCurrent)
        projections.cancel(); XCTAssertFalse(projections.markersAreCurrent)
        projections.layers = []
        XCTAssertTrue(projections.markersAreCurrent)
        XCTAssertEqual(projections.sheet?.id,snapshot)
        projections.update(nil)
        XCTAssertNil(projections.sheet); XCTAssertTrue(projections.images.isEmpty); XCTAssertTrue(projections.icons.isEmpty)
        XCTAssertFalse(projections.markersAreCurrent)
        let afterRevision = await source.document.revision,afterHistory = await source.document.history()
        XCTAssertEqual(afterRevision,revision); XCTAssertEqual(afterHistory,history)
        XCTAssertEqual(try Data(contentsOf: fixture.file),bytes)
        await parent.shutdown()
    }

    private func room() -> BlockClipboard {
        var indices = [UInt32](repeating: 0,count: 8*6*8)
        indices[0] = 1
        let entities: [NBT] = [1,2].map { identity in .compound([
            "id":.string("minecraft:cow"),"UUID":.ints([Int32(identity),0,0,0]),
            "Pos":.list(type: 6,[.double(4.5),.double(3),.double(4.5)]),
            "Rotation":.list(type: 5,[.float(13),.float(-8)]),"Health":.float(10),"Foreign":.long(99)]) }
        return BlockClipboard(dataVersion: 3955,size: SIMD3(8,6,8),palette: [.air,BlockState(name: "minecraft:stone",properties: [:])],indices: indices,objects: [],entities: entities)
    }

    private func canvas(_ sheet: ProjectionSheet,index: Int) throws -> IsolateProjectionCanvas {
        let view = sheet.views[index],canvas = IsolateProjectionCanvas(frame: CGRect(x: 0,y: 0,width: 320,height: 240))
        canvas.projection = view
        canvas.image = try XCTUnwrap(PixelImage.rgba(Data(view.pixels),width: view.pixelWidth,height: view.pixelHeight))
        canvas.entities = sheet.entities; canvas.canSelect = true
        canvas.icons = sheet.icons.compactMapValues { PixelImage.rgba(Data($0.pixels),width: $0.width,height: $0.height) }
        return canvas
    }

    private func event(_ type: NSEvent.EventType,at point: CGPoint,in view: NSView,clicks: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type,location: view.convert(point,to: nil),modifierFlags: [],timestamp: 1,
            windowNumber: 0,context: nil,eventNumber: 1,clickCount: clicks,pressure: 1))
    }
}
