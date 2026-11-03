import DataUI
import Inspection
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import Voxel

struct CursorInspectionPanel: View {
    static let height: CGFloat = 112
    @Bindable var session: DocumentSession
    let inspection: SceneInspection
    @Bindable var preview: CursorPreview

    var body: some View {
        Group {
            if session.cursorMode, !inspection.name.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    ZStack {
                        Color(red: 0.57, green: 0.77, blue: 0.86)
                        if session.cursorMode, preview.running {
                            Text("…").font(Appearance.body)
                        } else if !preview.message.isEmpty {
                            Text("Preview unavailable").font(Appearance.note).multilineTextAlignment(.center).padding(4)
                                .hoverHint(preview.message)
                        } else if session.cursorMode, let image = preview.image {
                            Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
                        }
                    }.frame(width: 96, height: 96).border(Appearance.muted, width: 1)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(inspection.name).font(Appearance.body).lineLimit(2)
                        if let entity = inspection.entity {
                            PositionCoordinates(position: entity.position)
                        } else if let point = inspection.block {
                            PositionCoordinates(position: point.vector, integral: true)
                        }
                    }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Color.clear
            }
        }.padding(8).frame(height: Self.height, alignment: .topLeading).frame(maxWidth: .infinity, alignment: .leading)
            .background(Appearance.paper).overlay(alignment: .top) { Rectangle().fill(Appearance.muted).frame(height: 1) }
    }

}
