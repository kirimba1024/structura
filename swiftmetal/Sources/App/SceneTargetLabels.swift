import SwiftUI

struct SceneTargetLabels: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var editing: EditingSession

    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0/30)) { _ in
                if session.cursorMode,let entity = editing.selectedEntity,let box = editing.selectedEntityBox {
                    label(ObjectNames.label(entity),box: box,selected: true,size: geometry.size)
                }
                if session.cursorMode,let box = session.hoverBox,session.inspection.entity != editing.selectedEntity || editing.selectedEntity == nil {
                    label(session.inspection.name,box: box,selected: false,size: geometry.size)
                }
            }
        }.allowsHitTesting(false)
    }

    @ViewBuilder private func label(_ name: String,box: OutlineBox,selected: Bool,size: CGSize) -> some View {
        let camera = CameraSnapshot(position: session.camera.position,forward: session.camera.forward,
            aspect: Float(max(1,size.width)/max(1,size.height)),inputAt: nil)
        let top = SIMD3((box.lower.x+box.upper.x)/2,box.upper.y+0.15,(box.lower.z+box.upper.z)/2)
        if let point = camera.project(top),abs(point.x) <= 1,abs(point.y) <= 1 {
            let text = name
            let width = min(240,max(1,size.width-16),max(64,CGFloat(text.count)*9+12))
            let x = min(max(width/2+8,CGFloat(point.x+1)*size.width/2),size.width-width/2-8)
            let y = min(max(24,CGFloat(1-point.y)*size.height/2-16),size.height-24)
            Text(text).font(Appearance.body).foregroundStyle(selected ? Color.yellow : .white)
                .lineLimit(1).multilineTextAlignment(.center)
                .shadow(color: .black,radius: 0,x: -1,y: -1).shadow(color: .black,radius: 0,x: 1,y: 1)
                .shadow(color: .black,radius: 0,x: 1,y: -1).shadow(color: .black,radius: 0,x: -1,y: 1)
                .frame(width: width).position(x: x,y: y)

        }
    }
}
