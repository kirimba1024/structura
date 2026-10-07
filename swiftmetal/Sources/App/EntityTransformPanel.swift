import SwiftUI

struct EntityTransformPanel: View {
    @Bindable var session: EditorSession

    var body: some View {
        let transform = session.entityTransform
        VStack(alignment: .leading,spacing: 4) {
            if transform.pose(in: session) != nil {
                HStack {
                    ForEach(0..<3) { axis in
                        Text(["X","Y","Z"][axis]).foregroundStyle(Appearance.axes[axis])
                        TextField("Position",value: coordinate(axis),format: .number.precision(.fractionLength(0...3)))
                            .modifier(PixelTextFieldAppearance()).onSubmit { transform.finishGesture(in: session) }
                    }
                }
                HStack {
                    Text("Yaw")
                    TextField("Yaw",value: angle(0),format: .number.precision(.fractionLength(0...2)))
                        .modifier(PixelTextFieldAppearance()).onSubmit { transform.finishGesture(in: session) }
                    if transform.supportsPitch(in: session) {
                        Text("Pitch")
                        TextField("Pitch",value: angle(1),format: .number.precision(.fractionLength(0...2)))
                            .modifier(PixelTextFieldAppearance()).onSubmit { transform.finishGesture(in: session) }
                    }
                    Toggle("Snap",isOn: Binding(get: { transform.snap },set: { transform.snap = $0 })).toggleStyle(.checkbox)
                        .help("Move: 1 block · Rotate: 15°")
                }
                PanelNote("Drag the object to place it, an axis to move, or a ring to rotate.")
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
        Binding(get: { let pose = session.entityTransform.pose(in: session); return axis == 0 ? pose?.yaw ?? 0 : pose?.pitch ?? 0 },set: { value in
            guard var pose = session.entityTransform.pose(in: session) else { return }
            if axis == 0 { pose.yaw = value } else { pose.pitch = value }
            session.entityTransform.update(pose,in: session)
        })
    }
}
