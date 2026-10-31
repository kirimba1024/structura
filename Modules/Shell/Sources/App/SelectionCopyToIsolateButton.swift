import Editing
import PixelUI
import SwiftUI

struct SelectionCopyToIsolateButton: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var showsTitle = false
    private let title = "Copy to Isolate"
    private let detail = "Open an independent copy of this selected object or region in Isolate, selected and ready to edit. The source stays unchanged. Existing room changes are reviewed before replacement."
    var disabledReason: String? { SelectionActions.unavailable(editing: editing,session: session) ?? session.isolateSelectionUnavailable }

    var body: some View {
        if showsTitle {
            Button(action: perform) {
                HStack(spacing: 4) {
                    ActionIcon("cube.transparent").font(.system(size: 14)).frame(width: 16,height: 16)
                    Text(title).font(Appearance.note).lineLimit(1)
                }
            }.buttonStyle(PixelButtonStyle(horizontalPadding: 4)).disabled(disabledReason != nil)
                .hoverHint(title+"\n"+detail+(disabledReason.map { "\nUnavailable: "+$0 } ?? ""))
                .accessibilityLabel(title).accessibilityHint(disabledReason ?? detail)
        } else { IconActionButton("cube.transparent",title: title,detail: detail,disabledReason: disabledReason,action: perform) }
    }

    func perform() {
        guard disabledReason == nil else { return }
        session.isolateSelection()
    }
}
