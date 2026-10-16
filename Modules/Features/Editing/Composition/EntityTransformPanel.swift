import DataUI
import PixelUI
import Meshing
import MapsCore
import SwiftUI

struct EntityTransformPanel: View {
    @Bindable var session: DocumentSession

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
                RotationValuesPanel(labels: ["X · Pitch","Y · Yaw"],axes: transform.supportsPitch(in: session) ? [1,0] : [1],
                    relative: { angle($0,relative: true) },absolute: { angle($0,relative: false) },
                    resetRelative: { reset(relative: true) },resetAbsolute: { reset(relative: false) },finish: { transform.finishGesture(in: session) })
                HStack {
                    Toggle("Snap to grid",isOn: Binding(get: { transform.snap },set: { transform.snap = $0 })).toggleStyle(.checkbox)
                        .help("Move in whole blocks and rotate in 15° steps. Hold Shift for 5° rotation.")
                    Spacer(minLength: 0)
                    Text("Shift: 5°").font(Appearance.note)
                    PanelHelp(transform.supportsPitch(in: session) ? "Yaw turns around world Y; pitch turns around local X. Drag a ring or its square handle. Snap moves in whole blocks and rotates in 15° steps; Shift uses 5° steps." : "Yaw turns around world Y. This model has no supported pitch control. Snap moves in whole blocks and rotates in 15° steps; Shift uses 5° steps.")
                }
            }
        }.padding(8).disabled(session.editing?.busy == true)
    }

    private func coordinate(_ axis: Int) -> Binding<Double> {
        Binding(get: { session.entityTransform.pose(in: session)?.position[axis] ?? 0 },set: { value in
            guard var pose = session.entityTransform.pose(in: session) else { return }
            pose.position[axis] = value; session.entityTransform.update(pose,in: session)
        })
    }

    private func angle(_ axis: Int,relative: Bool) -> Binding<Double> {
        Binding(get: {
            let pose = session.entityTransform.pose(in: session),baseline = session.entityTransform.referencePose(in: session)
            let value = axis == 1 ? pose?.yaw ?? 0 : pose?.pitch ?? 0
            guard relative else { return value }
            let offset = value-(axis == 1 ? baseline?.yaw ?? 0 : baseline?.pitch ?? 0)
            return axis == 1 ? atan2(sin(offset*Double.pi/180),cos(offset*Double.pi/180))*180/Double.pi : offset
        },set: { value in
            guard var pose = session.entityTransform.pose(in: session) else { return }
            let baseline = session.entityTransform.referencePose(in: session)
            let absolute = value+(relative ? axis == 1 ? baseline?.yaw ?? 0 : baseline?.pitch ?? 0 : 0)
            if axis == 1 { pose.yaw = absolute } else { pose.pitch = absolute }
            session.entityTransform.update(pose,in: session)
        })
    }

    private func reset(relative: Bool) {
        guard var pose = session.entityTransform.pose(in: session) else { return }
        let baseline = relative ? session.entityTransform.referencePose(in: session) : nil
        pose.yaw = baseline?.yaw ?? 0; pose.pitch = baseline?.pitch ?? 0
        session.entityTransform.update(pose,in: session); session.entityTransform.finishGesture(in: session)
    }
}
