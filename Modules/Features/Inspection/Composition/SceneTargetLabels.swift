import Editing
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
            if session.showsScenePlayerLabel,let player = session.scenePlayer.displayed,let entity = session.scenePlayer.entity,let bounds = EntityBounds.box(entity) {
                let box = OutlineBox(lower: bounds.lower,upper: bounds.upper)
                label(player.name,box: box,color: session.scenePlayer.selected == nil ? .white : .yellow,size: geometry.size)
                if session.cursorMode,MapMarkerLayout.same(session.inspection.entity,entity) {
                    let p = entity.position,health = player.player["Health"]?.number ?? 20
                    let mode = ["Survival","Creative","Adventure","Spectator"]
                    let index = player.player["playerGameType"]?.integer ?? 0
                    let title = mode.indices.contains(index) ? mode[index] : "Player"
                    label(String(format: "%@ · HP %.0f · XYZ %.1f %.1f %.1f",title,health,p.x,p.y,p.z),box: box,color: .cyan,size: geometry.size,offset: 22)
                }
            }
            if session.cursorMode,let entity = editing.sceneEntity,let box = editing.sceneEntityBox {
                label(ObjectNames.label(entity),box: box,color: .yellow,size: geometry.size)
            }
            if session.cursorMode,!editing.isStamping,editing.brushModel.pointerTool == .select,!session.entityDrag.isDragging,editing.preview == nil,!editing.busy,let box = session.hoverBox,!MapMarkerLayout.same(session.inspection.entity,session.scenePlayer.entity),session.inspection.entity != editing.selectedEntity || editing.selectedEntity == nil {
                label(session.inspection.name,box: box,color: .white,size: geometry.size)
            }
        }.allowsHitTesting(false)
    }

    @ViewBuilder private func label(_ name: String,box: OutlineBox,color: Color,size: CGSize,offset: CGFloat = 0) -> some View {
        let presented = session.cameraPresentation
        let camera = CameraSnapshot(position: presented.position,forward: presented.forward,
            aspect: Float(max(1,size.width)/max(1,size.height)),inputAt: nil)
        let top = SIMD3((box.lower.x+box.upper.x)/2,box.upper.y+0.15,(box.lower.z+box.upper.z)/2)
        if let point = camera.project(top),abs(point.x) <= 1,abs(point.y) <= 1 {
            let text = name
            let width = min(380,max(1,size.width-16),max(64,CGFloat(text.count)*9+12))
            let x = min(max(width/2+8,CGFloat(point.x+1)*size.width/2),size.width-width/2-8)
            let y = min(max(24,CGFloat(1-point.y)*size.height/2-16+offset),size.height-24)
            Text(text).font(Appearance.body).foregroundStyle(color)
                .lineLimit(1).multilineTextAlignment(.center)
                .shadow(color: .black,radius: 0,x: -1,y: -1).shadow(color: .black,radius: 0,x: 1,y: 1)
                .shadow(color: .black,radius: 0,x: 1,y: -1).shadow(color: .black,radius: 0,x: -1,y: 1)
                .frame(width: width).position(x: x,y: y)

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
