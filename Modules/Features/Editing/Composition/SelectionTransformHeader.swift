import Editing
import PixelUI
import WorldModel
import SwiftUI

struct SelectionTransformHeader: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession

    var body: some View {
        Group {
            if editing.preview?.placement?.clipboard.isEntityOnly != true,session.scenePlayer.selected != nil || editing.selectedEntity != nil {
                EntityTransformPanel(session: session,compact: true,showsLabels: true)
            } else {
                VStack(alignment: .leading,spacing: 4) {
                    Text("Position").font(Appearance.note).frame(height: 16,alignment: .leading)
                        .hoverHint("Position\nMove the selected contents. This keeps their shape and size.")
                    HStack(spacing: 4) {
                        ForEach(BlockAxis.allCases,id: \.self) { axis in
                            if editing.preview?.placement?.clipboard.isEntityOnly == true {
                                TextField("",value: entityCoordinate(axis),format: .number.precision(.fractionLength(0...3)))
                                    .modifier(PixelTextFieldAppearance(axis: axis.index,title: "Position",detail: "Set this entity placement's position. Apply accepts the copy; Esc cancels it."))
                            } else { TextField("",value: coordinate(axis),formatter: Formatter.blockCoordinate)
                                .modifier(PixelTextFieldAppearance(axis: axis.index,title: "Position",detail: "Move the selected contents in whole blocks. Return finishes the move; Apply accepts a pending preview. Adjust selection boundaries in Selected blocks."))
                                .onSubmit { editing.blockTransform.finish(in: editing) }
                            }
                        }
                    }
                    Text("Rotation").font(Appearance.note).frame(height: 16,alignment: .leading)
                        .hoverHint("Rotation\nTurn blocks in 90° steps around the colored world axes.")
                    BlockRotationPanel(editing: editing,compact: true)
                }
            }
        }.frame(height: Appearance.controlHeight*2+32+Appearance.grid*3,alignment: .topLeading)
            .disabled(editing.busy || editing.fileBusy)
    }

    private func entityCoordinate(_ axis: BlockAxis) -> Binding<Double> {
        Binding(get: { editing.preview?.placement?.position[axis.index] ?? 0 },set: { editing.setPlacementCoordinate(axis,to: $0) })
    }

    private func coordinate(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { (editing.preview?.placement?.origin ?? editing.selection?.lower ?? .zero)[axis] },set: { value in
            if let placement = editing.preview?.placement,placement.source == nil {
                editing.setPlacementCoordinate(axis,to: Double(value))
            } else if let point = editing.preview?.placement?.origin ?? editing.selection?.lower {
                var coordinates = point.vector
                coordinates[axis.index] = Double(value)
                editing.blockTransform.move(BlockPosition(x: Int(coordinates.x),y: Int(coordinates.y),z: Int(coordinates.z)),in: editing)
            }
        })
    }
}
