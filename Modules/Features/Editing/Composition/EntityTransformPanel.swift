import DataUI
import PixelUI
import Meshing
import MapsCore
import WorldModel
import SwiftUI

struct EntityTransformPanel: View {
    @Bindable var session: DocumentSession
    var compact = false

    var body: some View {
        let transform = session.entityTransform
        VStack(alignment: .leading,spacing: 4) {
            if transform.pose(in: session) != nil {
                HStack(spacing: 4) {
                    ForEach(0..<3) { axis in
                        TextField("",value: coordinate(axis),format: .number.precision(.fractionLength(0...3)))
                            .modifier(PixelTextFieldAppearance(axis: axis,title: "Position",detail: "Set this object's position in the active document. Structures use local coordinates; worlds use world coordinates. Decimal values place it between block boundaries. Press Return to finish one undoable move."))
                            .onSubmit { transform.finishGesture(in: session) }
                    }
                }
                if compact,transform.attachment(in: session) == nil {
                    HStack(spacing: 4) {
                        TextField("",value: angle(1),format: .number.precision(.fractionLength(0...2)))
                            .modifier(PixelTextFieldAppearance(axis: 1,title: "Body facing · yaw",detail: "Set horizontal facing in degrees. Return finishes one undoable turn."))
                            .onSubmit { transform.finishGesture(in: session) }
                        if transform.supportsPitch(in: session) {
                            TextField("",value: angle(0),format: .number.precision(.fractionLength(0...2)))
                                .modifier(PixelTextFieldAppearance(axis: 0,title: "Head tilt · pitch",detail: "Set up/down head tilt in degrees. Return finishes one undoable turn."))
                                .onSubmit { transform.finishGesture(in: session) }
                        }
                        IconActionButton("camera",title: "Look at camera",detail: "Turn this creature toward the camera.") { transform.look(at: session.camera.position,in: session) }
                        IconActionButton("grid",title: "Snap movement and facing",detail: "Snap feet to block centers and rotation to 15° steps; Shift uses 5°.",selected: transform.snap) { transform.snap.toggle() }
                    }
                } else if let attachment = transform.attachment(in: session) {
                    VStack(spacing: 4) {
                        ForEach(BlockAxis.allCases.filter { attachment.axes.contains($0) },id: \.self) { axis in
                            HStack(spacing: 4) {
                                Rectangle().fill(Appearance.axes[axis.index]).frame(width: Appearance.grid,height: Appearance.controlHeight-Appearance.grid*2).accessibilityHidden(true)
                                IconActionButton("rotate.left",title: "Rotate −90° around "+axis.rawValue,detail: "Turn the attached object one quarter turn backwards around world "+axis.rawValue+". Undo restores its previous state.") { transform.turn(axis,quarters: -1,in: session) }
                                IconActionButton("rotate.right",title: "Rotate +90° around "+axis.rawValue,detail: "Turn the attached object one quarter turn forwards around world "+axis.rawValue+". Undo restores its previous state.") { transform.turn(axis,quarters: 1,in: session) }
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
                if !compact,transform.supportsPitch(in: session) {
                    HStack(spacing: 4) {
                        IconActionButton("camera",title: "Look at camera",detail: "Turn this creature to face the camera. Undo restores its previous facing.") { transform.look(at: session.camera.position,in: session) }
                        IconActionButton("scope",title: "Look at point",detail: "Choose a block or creature to aim at. Esc cancels the target choice; Undo restores an accepted turn.") {
                            transform.pickingLookTarget = true; session.startSelecting()
                            session.editing?.statusModel.message = "Click a block or creature to look at it · Esc cancels"
                        }
                    }.buttonStyle(PixelButtonStyle())
                }
                if !compact,transform.attachment(in: session) == nil { HStack {
                    Toggle("Snap to grid",isOn: Binding(get: { transform.snap },set: { transform.snap = $0 })).toggleStyle(PixelToggleStyle())
                        .hoverHint("Place the object's feet at the center of a block in X/Z, keeping its height. Rotate in 15° steps; hold Shift for 5°.")
                    Spacer(minLength: 0)
                    Text("Shift: 5°").font(Appearance.note)
                    PanelHelp(transform.supportsPitch(in: session) ? "The disc at the feet turns the body. The head handle changes only its up / down tilt. Look at camera and Look at point aim the whole creature. Snap uses 15° steps; Shift uses 5° steps." : "The disc at the feet changes facing. This model has no supported head tilt. Snap uses 15° steps; Shift uses 5° steps.")
                } }
            }
        }.padding(compact ? 0 : 8).disabled(session.editing?.busy == true)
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
