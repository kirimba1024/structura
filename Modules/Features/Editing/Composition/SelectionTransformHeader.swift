import Editing
import PixelUI
import SwiftUI
import WorldModel

struct SelectionTransformHeader: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession

    var body: some View {
        Group {
            if editing.preview?.placement?.clipboard.isEntityOnly != true, session.scenePlayer.selected != nil || editing.selectedEntity != nil {
                EntityTransformPanel(session: session, compact: true)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if editing.preview?.placement.map({ $0.source == nil }) == true {
                        HStack(spacing: 4) {
                            ForEach(BlockAxis.allCases, id: \.self) { axis in
                                if editing.preview?.placement?.clipboard.isEntityOnly == true {
                                    EditingCoordinateField(
                                        title: "Placement destination", value: entityCoordinate(axis), axis: axis,
                                        detail:
                                            "Set this entity copy's position in blocks. Decimal values are supported. Apply accepts the copy; Esc cancels it.")
                                } else {
                                    PixelIntegerField(
                                        "Placement destination", value: coordinate(axis),
                                        range: axis == .y
                                            ? CoordinateLimits.height.lowerBound...(CoordinateLimits.height.upperBound - 1) : CoordinateLimits.horizontal,
                                        axis: axis.index, detail: "Move this copy in whole blocks. Apply accepts the placement; Esc cancels it."
                                    )
                                    .onSubmit { editing.blockTransform.finish(in: editing) }
                                }
                            }
                            Text("blocks").font(Appearance.note)
                        }
                    } else {
                        SelectionBoundsPanel(editing: editing, pick: { session.startSelecting() }, compact: true)
                    }
                    BlockRotationPanel(editing: editing, compact: true)
                }
            }
        }.frame(minHeight: Appearance.controlHeight * 2 + Appearance.grid, alignment: .topLeading)
            .disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil)
    }

    private func entityCoordinate(_ axis: BlockAxis) -> Binding<Double> {
        Binding(get: { editing.preview?.placement?.position[axis.index] ?? 0 }, set: { editing.setPlacementCoordinate(axis, to: $0) })
    }

    private func coordinate(_ axis: BlockAxis) -> Binding<Int> {
        Binding(
            get: { (editing.preview?.placement?.origin ?? editing.selection?.lower ?? .zero)[axis] },
            set: { value in
                if let placement = editing.preview?.placement, placement.source == nil {
                    editing.setPlacementCoordinate(axis, to: Double(value))
                } else if let point = editing.preview?.placement?.origin ?? editing.selection?.lower {
                    var coordinates = point.vector
                    coordinates[axis.index] = Double(value)
                    editing.blockTransform.move(BlockPosition(x: Int(coordinates.x), y: Int(coordinates.y), z: Int(coordinates.z)), in: editing)
                }
            })
    }
}
