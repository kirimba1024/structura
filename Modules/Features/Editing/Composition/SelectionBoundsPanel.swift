import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionBoundsPanel: View {
    @Bindable var editing: EditingSession
    var pick: (() -> Void)?
    var compact = false
    var showsCoordinates = true

    var body: some View {
        Group {
            if showsCoordinates { coordinates }
        }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
    }

    private struct InputTarget: Hashable {
        let editing: ObjectIdentifier
        let selection: UInt64
        let corner: Bool
        let axis: BlockAxis
    }

    private var coordinates: some View {
        VStack(spacing: 4) {
            ForEach(editing.cornerA == editing.cornerB || editing.cornerB == nil ? [false] : [false, true], id: \.self) { corner in
                HStack(spacing: 4) {
                    Button {
                        editing.selectionModel.pickingCorner = corner
                        pick?()
                    } label: {
                        Text(corner ? "B" : "A").foregroundStyle(Appearance.axes[corner ? 2 : 0])
                    }
                    .frame(width: 28).hoverHint("Pick corner \(corner ? "B" : "A") in the scene")
                    ForEach(BlockAxis.allCases, id: \.self) { axis in
                        let range = axis == .y ? editing.height.minimum...editing.height.maximum - 1 : CoordinateLimits.horizontal
                        PixelCommittedIntegerField(
                            "Corner \(corner ? "B" : "A") " + axis.rawValue, value: coordinate(axis, corner: corner),
                            range: range,
                            identity: {
                                AnyHashable(
                                    InputTarget(editing: ObjectIdentifier(editing), selection: editing.selectionModel.targetVersion, corner: corner, axis: axis)
                                )
                            }
                        )
                        .modifier(
                            PixelTextFieldAppearance(
                                axis: axis.index, title: "Corner \(corner ? "B" : "A")",
                                detail:
                                    "Range: \(range.lowerBound)…\(range.upperBound) blocks. Set the selection boundary with Return. Esc or leaving the field restores its current coordinate. Contents stay in place."
                            )
                        )
                        .font(compact ? Appearance.note.monospaced() : Appearance.body)
                    }
                    Text("blocks").font(Appearance.note)
                }
            }
        }
    }

    private func coordinate(_ axis: BlockAxis, corner: Bool) -> Binding<Int> {
        Binding(
            get: {
                let point = (corner ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition.zero
                return point[axis]
            }, set: { editing.setCornerCoordinate($0, second: corner, axis: axis) })
    }
}
