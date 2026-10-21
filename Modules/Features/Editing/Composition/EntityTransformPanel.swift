import DataUI
import PixelUI
import Meshing
import MapsCore
import WorldModel
import SwiftUI

struct EntityTransformPanel: View {
    @Bindable var session: DocumentSession

    var body: some View {
        let transform = session.entityTransform
        VStack(alignment: .leading,spacing: 4) {
            if transform.pose(in: session) != nil {
                Text("World position").font(Appearance.note)
                HStack(spacing: 4) {
                    ForEach(0..<3) { axis in
                        Text(["X","Y","Z"][axis]).foregroundStyle(Appearance.axes[axis])
                        TextField("Position",value: coordinate(axis),format: .number.precision(.fractionLength(0...3)))
                            .modifier(PixelTextFieldAppearance()).onSubmit { transform.finishGesture(in: session) }
                            .hoverHint(["X · East / West","Y · Height","Z · South / North"][axis]+"\nSet this object's position in world blocks. Decimal values place it between block boundaries. Press Return to finish one undoable move.")
                    }
                }
                if let attachment = transform.attachment(in: session) {
                    VStack(spacing: 4) {
                        ForEach(BlockAxis.allCases.filter { attachment.axes.contains($0) },id: \.self) { axis in
                            HStack(spacing: 4) {
                                Text(axis.rawValue).foregroundStyle(Appearance.axes[axis.index]).frame(width: 14)
                                Button("−90°") { transform.turn(axis,quarters: -1,in: session) }
                                Button("+90°") { transform.turn(axis,quarters: 1,in: session) }
                            }
                        }
                    }.buttonStyle(PixelButtonStyle(expands: true))
                    Text("Attached objects move in whole blocks.").font(Appearance.note)
                } else {
                    Text("Body facing").font(Appearance.note)
                    RotationValuesPanel(axes: [1],values: angle,reset: { reset(1) },finish: { transform.finishGesture(in: session) })
                    if transform.supportsPitch(in: session) {
                        Text("Head tilt").font(Appearance.note)
                        RotationValuesPanel(axes: [0],values: angle,reset: { reset(0) },finish: { transform.finishGesture(in: session) })
                        Text("Up / down only. Horizontal facing turns the body.").font(Appearance.note)
                    }
                }
                if transform.supportsPitch(in: session) {
                    HStack(spacing: 4) {
                        Button("Look at camera",systemImage: "camera") { transform.look(at: session.camera.position,in: session) }
                        Button("Look at point",systemImage: "scope") {
                            transform.pickingLookTarget = true; session.startSelecting()
                            session.editing?.statusModel.message = "Click a block or creature to look at it · Esc cancels"
                        }
                    }.buttonStyle(PixelButtonStyle())
                }
                if transform.attachment(in: session) == nil { HStack {
                    Toggle("Snap to grid",isOn: Binding(get: { transform.snap },set: { transform.snap = $0 })).toggleStyle(.checkbox)
                        .hoverHint("Place the object's feet at the center of a block in X/Z, keeping its height. Rotate in 15° steps; hold Shift for 5°.")
                    Spacer(minLength: 0)
                    Text("Shift: 5°").font(Appearance.note)
                    PanelHelp(transform.supportsPitch(in: session) ? "The disc at the feet turns the body. The head handle changes only its up / down tilt. Look at camera and Look at point aim the whole creature. Snap uses 15° steps; Shift uses 5° steps." : "The disc at the feet changes facing. This model has no supported head tilt. Snap uses 15° steps; Shift uses 5° steps.")
                } }
            }
        }.padding(8).disabled(session.editing?.busy == true)
    }

    private func coordinate(_ axis: Int) -> Binding<Double> {
        Binding(get: { session.entityTransform.pose(in: session)?.position[axis] ?? 0 },set: { value in
            guard var pose = session.entityTransform.pose(in: session) else { return }
            pose.position[axis] = value; session.entityTransform.update(pose,in: session)
        })
    }

    private func angle(_ axis: Int) -> Binding<Double> {
        Binding(get: {
            let pose = session.entityTransform.pose(in: session)
            return axis == 1 ? pose?.yaw ?? 0 : pose?.pitch ?? 0
        },set: { value in
            guard var pose = session.entityTransform.pose(in: session) else { return }
            if axis == 1 { pose.yaw = value } else { pose.pitch = value }
            session.entityTransform.update(pose,in: session)
        })
    }

    private func reset(_ axis: Int) {
        guard var pose = session.entityTransform.pose(in: session) else { return }
        if axis == 1 { pose.yaw = 0 } else { pose.pitch = 0 }
        session.entityTransform.update(pose,in: session); session.entityTransform.finishGesture(in: session)
    }
}
