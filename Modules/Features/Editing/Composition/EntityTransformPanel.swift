import DataUI
import MapsCore
import Meshing
import PixelUI
import SwiftUI
import WorldModel

struct EntityTransformPanel: View {
    @Bindable var session: DocumentSession
    var compact = false
    var target: SelectionInspectorTarget? = nil

    var body: some View {
        let transform = session.entityTransform
        VStack(alignment: .leading, spacing: 4) {
            if transform.pose(in: session) != nil {
                HStack(spacing: 4) {
                    ForEach(0..<3) { axis in
                        EditingCoordinateField(
                            title: "Position", value: coordinate(axis), axis: BlockAxis.allCases[axis],
                            detail:
                                "Position in blocks. Structures use local coordinates; worlds use world coordinates. Decimal values are supported for creatures; attached objects move in whole blocks. Return finishes one undoable move."
                        )
                        .onSubmit { finish() }
                    }
                    Text("blocks").font(Appearance.note)
                }
                if compact, transform.attachment(in: session) == nil {
                    HStack(spacing: 4) {
                        if transform.supportsFacing(in: session) {
                            TextField("", value: angle(1), format: .number.precision(.fractionLength(0...2)))
                                .modifier(
                                    PixelAngleFieldAppearance(
                                        title: "Body facing · yaw", detail: transform.facingDetail)
                                )
                                .onSubmit { finish() }
                        }
                        if transform.supportsPitch(in: session) {
                            TextField("", value: angle(0), format: .number.precision(.fractionLength(0...2)))
                                .modifier(PixelAngleFieldAppearance(pitch: true, title: "Head tilt · pitch", detail: transform.headTiltDetail(in: session)))
                                .onSubmit { finish() }
                        }
                        if transform.supportsPitch(in: session) {
                            IconActionButton("person.crop.rectangle", title: "Look at camera", detail: "Turn this creature toward the camera.") {
                                transform.look(at: session.camera.position, in: session)
                            }
                        }
                        IconActionButton(
                            "grid", title: "Snap movement and facing", detail: "Snap feet to block centers and rotation to 15° steps; Shift uses 5°.",
                            selected: transform.snap
                        ) { transform.snap.toggle() }
                    }
                } else if let attachment = transform.attachment(in: session) {
                    PixelActionGroup {
                        ForEach(BlockAxis.allCases.filter { attachment.axes.contains($0) }, id: \.self) { axis in
                            HStack(spacing: Appearance.grid) {
                                Text(axis.rawValue).font(Appearance.note).foregroundStyle(Appearance.axes[axis.index])
                                IconActionButton(
                                    CommandIcon.rotateLeft.symbol, title: "Rotate −90° around " + axis.rawValue,
                                    detail: "Turn the attached object one quarter turn backwards around world " + axis.rawValue
                                        + ". Undo restores its previous state.", borderColor: Appearance.axes[axis.index]
                                ) { transform.turn(axis, quarters: -1, in: session) }
                                IconActionButton(
                                    CommandIcon.rotate.symbol, title: "Rotate +90° around " + axis.rawValue,
                                    detail: "Turn the attached object one quarter turn forwards around world " + axis.rawValue
                                        + ". Undo restores its previous state.", borderColor: Appearance.axes[axis.index]
                                ) { transform.turn(axis, quarters: 1, in: session) }
                            }.fixedSize()
                        }
                    }.buttonStyle(PixelButtonStyle(expands: true))
                } else {
                    HStack(spacing: 4) {
                        if transform.supportsFacing(in: session) {
                            RotationValuesPanel(
                                axes: [1], values: angle, detail: { _ in transform.facingDetail }, reset: { reset(1) },
                                finish: { transform.finishGesture(in: session) })
                        }
                        if transform.supportsPitch(in: session) {
                            RotationValuesPanel(
                                axes: [0], values: angle, detail: { _ in transform.headTiltDetail(in: session) }, reset: { reset(0) },
                                finish: { transform.finishGesture(in: session) })
                        }
                    }
                }
                if !compact, transform.attachment(in: session) == nil {
                    PixelActionGroup {
                        if transform.supportsPitch(in: session) {
                            IconActionButton("person.crop.rectangle", title: "Look at camera", detail: "Turn toward the camera.") {
                                transform.look(at: session.camera.position, in: session)
                            }
                            IconActionButton("scope", title: "Look at point", detail: "Choose a block or creature to aim at. Esc cancels the choice.") {
                                transform.pickingLookTarget = true
                                session.startSelecting()
                                session.editing?.statusModel.message = "Click a block or creature to look at it · Esc cancels"
                            }
                        }
                        IconActionButton(
                            "grid", title: "Snap movement and facing", detail: "Snap feet to block centers and facing to 15° steps; Shift uses 5°.",
                            selected: transform.snap
                        ) { transform.snap.toggle() }
                        PanelHelp(
                            !transform.supportsFacing(in: session)
                                ? transform.facingUnavailableReason
                                : transform.supportsPitch(in: session)
                                    ? "The disc turns the body; the head handle tilts up/down. \(transform.headTiltDetail(in: session)) Look at camera and Look at point aim the creature. Snap uses 15° steps; Shift uses 5°."
                                    : "The disc changes facing. \(transform.headTiltUnavailableReason(in: session)) Snap uses 15° steps; Shift uses 5°.")
                    }
                }
            }
        }.padding(compact ? 0 : 8).disabled(
            reason: session.editing?.busy == true ? "Wait for the current edit to finish" : !isCurrent ? "The selected object has changed" : nil)
    }

    private var isCurrent: Bool { target == nil || target == session.selectionActionsTarget }

    private func finish() {
        if isCurrent { session.entityTransform.finishGesture(in: session) }
    }

    private func coordinate(_ axis: Int) -> Binding<Double> {
        Binding(
            get: { session.entityTransform.pose(in: session)?.position[axis] ?? 0 },
            set: { value in
                guard isCurrent else { return }
                guard var pose = session.entityTransform.pose(in: session) else { return }
                pose.position[axis] = value
                session.entityTransform.update(pose, in: session, snappingAlong: BlockAxis.allCases[axis])
            })
    }

    private func angle(_ axis: Int) -> Binding<Double> {
        Binding(
            get: {
                let pose = session.entityTransform.pose(in: session)
                return axis == 1 ? pose?.yaw ?? 0 : pose?.pitch ?? 0
            },
            set: { value in
                guard isCurrent else { return }
                guard var pose = session.entityTransform.pose(in: session) else { return }
                if axis == 1 { pose.yaw = value } else { pose.pitch = value }
                session.entityTransform.update(pose, in: session)
            })
    }

    private func reset(_ axis: Int) {
        guard var pose = session.entityTransform.pose(in: session) else { return }
        if axis == 1 { pose.yaw = 0 } else { pose.pitch = 0 }
        session.entityTransform.update(pose, in: session)
        session.entityTransform.finishGesture(in: session)
    }
}
