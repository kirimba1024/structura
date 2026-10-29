import Editing
import Assets
import DataUI
import WorldModel
import PixelUI
import Voxel
import Meshing
import MapsCore
import Document
import Rendering
import SwiftUI

struct SceneTargetLabels: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            let card = statusCard(size: geometry.size)
            if session.showsScenePlayerLabel,let player = session.scenePlayer.displayed,let entity = session.scenePlayer.entity,
               !MapMarkerLayout.same(entity,card?.entity),let bounds = EntityBounds.box(entity) {
                let box = OutlineBox(lower: bounds.lower,upper: bounds.upper)
                label(player.name,box: box,color: session.scenePlayer.selected == nil ? .white : .yellow,size: geometry.size)
            }
            if session.cursorMode,let entity = editing.sceneEntity,!MapMarkerLayout.same(entity,card?.entity),let box = editing.sceneEntityBox {
                label(ObjectNames.label(entity),box: box,color: .yellow,size: geometry.size)
            }
            if session.cursorMode,!editing.isStamping,editing.brushModel.pointerTool == .select,!session.entityDrag.isDragging,editing.preview == nil,!editing.busy,let box = session.hoverBox,!MapMarkerLayout.same(session.inspection.entity,card?.entity),!MapMarkerLayout.same(session.inspection.entity,session.scenePlayer.entity),session.inspection.entity != editing.selectedEntity || editing.selectedEntity == nil {
                label(session.inspection.name,box: box,color: .white,size: geometry.size)
            }
            if let card {
                EntityStatusCard(status: card.status,materials: editing.exportMaterials,selected: card.selected)
                    .frame(width: card.rect.width,height: card.rect.height,alignment: .topLeading).position(x: card.rect.midX,y: card.rect.midY)
            }
        }.allowsHitTesting(session.cursorMode)
    }

    private struct StatusCard {
        let entity: WorldEntity
        let status: EntityStatus
        let selected: Bool
        let rect: CGRect
    }

    private func statusCard(size: CGSize) -> StatusCard? {
        guard session.cursorMode,editing.preview == nil,!editing.busy,!editing.isStamping,!session.entityDrag.isDragging else { return nil }
        let player = session.showsScenePlayerLabel ? session.scenePlayer.selectedEntity : nil
        let selected = player ?? editing.selectedEntity
        let hovered = editing.brushModel.pointerTool == .select ? session.inspection.entity : nil
        guard let entity = selected ?? hovered else { return nil }
        if MapMarkerLayout.same(entity,session.scenePlayer.entity),!session.showsScenePlayerLabel { return nil }
        let active = MapMarkerLayout.same(entity,selected)
        let playerName = MapMarkerLayout.same(entity,session.scenePlayer.entity) ? session.scenePlayer.displayed?.name : nil
        let status = EntityStatus(entity: entity,name: playerName ?? ObjectNames.label(entity),guide: editing.exportMaterials?.guide)
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(position: presented.position,forward: presented.forward,aspect: Float(max(1,size.width)/max(1,size.height)),inputAt: nil)
        var points: [CGPoint] = []
        if let box = EntityBounds.box(entity) {
            for x in [box.lower.x,box.upper.x] { for y in [box.lower.y,box.upper.y] { for z in [box.lower.z,box.upper.z] {
                if let p = camera.project(SIMD3(x,y,z)),p.x.isFinite,p.y.isFinite {
                    points.append(CGPoint(x: CGFloat(p.x+1)*size.width/2,y: CGFloat(1-p.y)*size.height/2))
                }
            } } }
        } else if let p = camera.project(entity.position),p.x.isFinite,p.y.isFinite {
            points = [CGPoint(x: CGFloat(p.x+1)*size.width/2,y: CGFloat(1-p.y)*size.height/2)]
        }
        guard let first = points.first else { return nil }
        let target = points.dropFirst().reduce(CGRect(origin: first,size: CGSize(width: 1,height: 1))) { $0.union(CGRect(origin: $1,size: CGSize(width: 1,height: 1))) }
        let bounds = session.sceneControlBounds(CGRect(origin: .zero,size: size))
        guard bounds.intersects(target) else { return nil }
        let toolbar = CGRect(x: bounds.minX,y: bounds.minY,width: bounds.width,height: WorkspaceOverlays.compassSize+Appearance.controlHeight*2)
        let reach = GizmoMetrics.arrowLength+GizmoMetrics.expansionGap+GizmoMetrics.expansionRadius
        let exclusions = active ? [toolbar,target.insetBy(dx: -reach,dy: -reach)] : [toolbar]
        guard let rect = EntityStatusPlacement.frame(target: target,status: status,in: bounds,excluding: exclusions) else { return nil }
        return StatusCard(entity: entity,status: status,selected: active,rect: rect)
    }

    @ViewBuilder private func label(_ name: String,box: OutlineBox,color: Color,size: CGSize) -> some View {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(position: presented.position,forward: presented.forward,
            aspect: Float(max(1,size.width)/max(1,size.height)),inputAt: nil)
        let top = SIMD3((box.lower.x+box.upper.x)/2,box.upper.y+0.15,(box.lower.z+box.upper.z)/2)
        if let point = camera.project(top),abs(point.x) <= 1,abs(point.y) <= 1 {
            let text = name
            let width = min(380,max(1,size.width-16),max(64,CGFloat(text.count)*9+12))
            let x = min(max(width/2+8,CGFloat(point.x+1)*size.width/2),size.width-width/2-8)
            let y = min(max(24,CGFloat(1-point.y)*size.height/2-16),size.height-24)
            Text(text).font(Appearance.body).foregroundStyle(color)
                .lineLimit(1).multilineTextAlignment(.center)
                .shadow(color: .black,radius: 0,x: -1,y: -1).shadow(color: .black,radius: 0,x: 1,y: 1)
                .shadow(color: .black,radius: 0,x: 1,y: -1).shadow(color: .black,radius: 0,x: -1,y: 1)
                .frame(width: width).position(x: x,y: y).allowsHitTesting(false)

        }
    }
}

extension DocumentSession {
    var showsScenePlayerLabel: Bool {
        guard cursorMode,let entity = scenePlayer.entity,MapMarkerLayout.same(inspection.entity,entity) else { return false }
        let delta = entity.position-cameraPresentation.position
        return delta.x*delta.x+delta.y*delta.y+delta.z*delta.z <= 64*64
    }
}
