import DataEditing
import Editing
import PixelUI
import SwiftUI

struct IndividualTemplateActions: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var individual: IndividualSession
    let draft: IndividualInput
    var compact = false
    @State private var failureShown = false

    var body: some View {
        PixelActionGroup {
            if let failure = draft.failure {
                IconActionButton("exclamationmark.triangle", title: "Template needs attention", detail: failure) { failureShown.toggle() }
                    .frame(width: Appearance.controlHeight)
                    .hintPopover(isPresented: $failureShown) { Text(failure).font(Appearance.note).padding(8).frame(width: 264).background(Appearance.paper) }
            }
            IconActionButton(
                CommandIcon.validateCopy.symbol, title: "Validate copy",
                detail: "Check this copy's properties, inventory and quantity. The source and current selection stay unchanged.", enabled: !individual.busy
            ) {
                individual.refresh(in: session)
            }.frame(width: Appearance.controlHeight)

            place(in: session, target: .current)
            if editing.structure == nil {
                if let copy = session.applicationRoot.isolatedDocument {
                    place(in: copy, target: .structure)
                } else {
                    IconActionButton(
                        "plus.square", title: "Open Isolate", detail: "Open your independent room. This copy and its pending fields stay available for review.",
                        enabled: !session.applicationRoot.workshop.busy
                    ) {
                        session.showIsolate()
                    }.frame(width: Appearance.controlHeight)
                }
            } else if session !== session.applicationRoot, session.applicationRoot.editing?.structure == nil {
                place(in: session.applicationRoot, target: .world)
            }
        }.padding(compact ? 0 : 8)
            .disabled(individual.draft !== draft || !session.templateFieldsShown || individual.busy || editing.busy || editing.fileBusy)
    }

    private func place(in destination: DocumentSession, target: IndividualPlacementTarget) -> some View {
        let world = destination.editing?.structure == nil
        return IconActionButton(
            world ? "globe" : "cube.transparent", title: world ? "Place in world" : "Place in structure",
            detail: "Destination: " + destination.documentContextTitle
                + ". Validate this template and its pending fields, then choose a position in the scene. The source stays unchanged; Undo belongs to the destination.",
            enabled: individual.canPlace(in: session, target: target)
        ) {
            individual.place(in: session, target: target)
        }.frame(width: Appearance.controlHeight)
    }
}
