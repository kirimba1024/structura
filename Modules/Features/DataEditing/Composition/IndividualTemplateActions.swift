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
            if individual.placingInNewIsolate {
                TextActionButton("Cancel", detail: "Cancel creating Isolate and keep editing this copy.") {
                    individual.cancelNewIsolatePlacement()
                }.keyboardShortcut(.cancelAction)
            } else {
                actions.disabled(individual.busy || editing.busy || editing.fileBusy)
            }
        }.padding(compact ? 0 : 8)
            .disabled(individual.draft !== draft || !session.templateFieldsShown)
    }

    @ViewBuilder private var actions: some View {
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
                TextActionButton("Place in new Isolate", detail: "Open a new Isolate with this copy ready to place in Paint.") {
                    individual.place(in: session, target: .newIsolate)
                }.disabled(!individual.canPlace(in: session, target: .newIsolate))
            }
        } else if session !== session.applicationRoot, session.applicationRoot.editing?.structure == nil {
            place(in: session.applicationRoot, target: .world)
        }
    }

    private func place(in destination: DocumentSession, target: IndividualPlacementTarget) -> some View {
        let world = destination.editing?.structure == nil
        return IconActionButton(
            CommandIcon.placeCopy.symbol, title: world ? "Place in world" : "Place in structure",
            detail: "Destination: " + destination.documentContextTitle
                + ". Validate this template and its pending fields, then choose a position in the scene. The source stays unchanged; Undo belongs to the destination.",
            enabled: individual.canPlace(in: session, target: target)
        ) {
            individual.place(in: session, target: target)
        }.frame(width: Appearance.controlHeight)
    }
}
