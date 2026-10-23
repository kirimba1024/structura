import Editing
import PixelUI
import SwiftUI

struct IndividualTemplateActions: View {
    @Bindable var session: DocumentSession
    @Bindable var editing: EditingSession
    @Bindable var individual: IndividualSession
    let draft: IndividualDraft

    var body: some View {
        HStack(spacing: 4) {
            IconActionButton("arrow.clockwise",title: "Update preview",detail: "Validate this template's properties, inventory and quantity, then refresh its model. The document stays unchanged.",enabled: !individual.busy && editing.preview == nil) {
                individual.refresh(in: session)
            }.frame(width: Appearance.controlHeight)
            Spacer(minLength: 0)
            place(in: session,target: .current)
            if editing.structure == nil {
                if let copy = session.applicationRoot.workshop.editor {
                    place(in: copy,target: .structure)
                } else {
                    IconActionButton("plus.square",title: "New structure",detail: "Open an empty structure for direct building. This template and its pending input stay available in Individual.",enabled: !session.applicationRoot.workshop.busy) {
                        session.applicationRoot.workshop.createEmpty()
                    }.frame(width: Appearance.controlHeight)
                }
            } else if session !== session.applicationRoot,session.applicationRoot.editing?.structure == nil {
                place(in: session.applicationRoot,target: .world)
            }
        }.padding(8).frame(height: 44)
            .disabled(individual.draft !== draft || session.toolWorkspace != .individual || individual.busy || editing.busy || editing.fileBusy || editing.preview != nil)
    }

    private func place(in destination: DocumentSession,target: IndividualPlacementTarget) -> some View {
        let world = destination.editing?.structure == nil
        return IconActionButton(world ? "globe" : "shippingbox",title: world ? "Place in world" : "Place in structure",
                                detail: "Destination: "+destination.documentContextTitle+". Validate this template and its pending fields, then choose a position in the scene. The source stays unchanged; Undo belongs to the destination.",
                                enabled: individual.canPlace(in: session,target: target)) {
            individual.place(in: session,target: target)
        }.frame(width: Appearance.controlHeight)
    }
}
