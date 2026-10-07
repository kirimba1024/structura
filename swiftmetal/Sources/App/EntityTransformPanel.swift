import SwiftUI

struct EntityTransformPanel: View {
    @Bindable var session: EditorSession

    var body: some View {
        let transform = session.entityTransform
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                ForEach(EntityTransformMode.allCases,id: \.self) { mode in
                    Button(mode.rawValue) { transform.activate(mode,in: session) }
                        .buttonStyle(PixelButtonStyle(expands: true,selected: transform.enabled && transform.mode == mode))
                }
                Toggle("Snap",isOn: Binding(get: { transform.snap },set: { transform.snap = $0 })).toggleStyle(.checkbox)
                    .help("Move: 1 block · Rotate: 15°")
            }
            if let pose = transform.pose(in: session) {
                if transform.mode == .move {
                    HStack {
                        ForEach(0..<3) { axis in
                            Text(["X","Y","Z"][axis]).foregroundStyle(Appearance.axes[axis])
                            TextField("Position",value: coordinate(axis),format: .number.precision(.fractionLength(0...3))).modifier(PixelTextFieldAppearance())
                        }
                    }
                } else {
                    HStack {
                        Text("Yaw")
                        TextField("Yaw",value: angle(0),format: .number.precision(.fractionLength(0...2))).modifier(PixelTextFieldAppearance())
                        Text("Pitch")
                        TextField("Pitch",value: angle(1),format: .number.precision(.fractionLength(0...2))).modifier(PixelTextFieldAppearance())
                    }
                    PanelNote("Yaw: 0° South · 90° West · Pitch: −90° up, 90° down")
                }
                Text(String(format: "XYZ %.3f %.3f %.3f",pose.position.x,pose.position.y,pose.position.z)).font(Appearance.note).lineLimit(1)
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
