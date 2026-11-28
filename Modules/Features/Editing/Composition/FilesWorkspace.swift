import DataUI
import Editing
import PixelUI
import SwiftUI
import WorldModel

struct FilesWorkspace: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var maximumHeight: CGFloat = 400

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PixelActionGroup {
                PixelChoiceToggle(
                    selection: $session.fileFragmentsShown, values: (false, true), symbol: { $0 ? "square.stack" : "doc.text" },
                    title: { $0 ? "Fragment library" : "Saved files" },
                    detail: { $0 ? "Name, save and load clipboard fragments." : "Review files written or removed by accepted saves." })
                IconActionButton(
                    "square.and.arrow.down", title: "Import structure",
                    detail: "Choose a structure file and place its copy in Paint."
                ) { session.importClipboard() }
                IconActionButton(
                    CommandIcon.exportStructure.symbol, title: "Export structure",
                    detail: "Export this selection to a separate structure file."
                ) { editing.exportSelection() }
                .disabled(reason: editing.selection == nil && editing.virtualStructure == nil ? "Select blocks or a region first" : nil)
                IconActionButton(
                    CommandIcon.exportModel.symbol, title: "Export 3D model",
                    detail: "Export this selection's geometry and textures."
                ) { editing.exportModel() }
                .disabled(reason: editing.selection == nil && editing.virtualStructure == nil ? "Select blocks or a region first" : nil)
            }.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            if session.fileFragmentsShown {
                fragmentInput.padding(Appearance.panelPadding)
                ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight * 3 - Appearance.panelPadding * 4 - Appearance.grid - 1))
                {
                    VStack(alignment: .leading, spacing: Appearance.grid) {
                        ForEach(editing.fragments) { item in
                            HStack(spacing: Appearance.grid) {
                                Text(item.name + (item.legacy ? " (legacy)" : "")).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                IconActionButton(
                                    "square.and.arrow.down", title: "Load fragment · " + item.name,
                                    detail: "Load this fragment onto the clipboard. Place a copy to change the document."
                                ) { editing.loadFragment(item) }
                            }
                        }
                        feedback
                    }.padding(Appearance.panelPadding)
                }
            } else {
                ContentSizedScrollView(maximumHeight: max(28, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                    VStack(alignment: .leading, spacing: Appearance.grid) {
                        DocumentChangedFilesPanel(editing: editing, players: session.players, scrolls: false)
                        feedback
                    }.padding(Appearance.panelPadding)
                }
            }
        }.disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current edit or file operation to finish" : nil)
    }

    private var fragmentInput: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                TextField("Name", text: $editing.fragmentName).modifier(PixelTextFieldAppearance()).hoverHint(
                    "Fragment name\nName the clipboard copy to save in your fragment library.")
                TextField("Tags", text: $editing.fragmentTags).modifier(PixelTextFieldAppearance()).hoverHint("Fragment tags\nSeparate tags with commas.")
                IconActionButton(
                    "structura.save", title: "Save clipboard as fragment", detail: "Save a named clipboard copy with these tags and anchor.",
                    disabledReason: editing.clipboard == nil ? "Copy a selection first" : nil
                ) { editing.saveFragment() }
                IconActionButton("arrow.clockwise", title: "Refresh fragment library", detail: "Reload the saved fragments.") { editing.refreshFragments() }
            }
            HStack(spacing: Appearance.grid) {
                Text("Anchor").font(Appearance.note)
                ForEach(BlockAxis.allCases, id: \.self) { axis in
                    PixelIntegerField(
                        "Clipboard anchor", value: anchor(axis), range: 0...max(0, (editing.clipboard?.size[axis.index] ?? 1) - 1), axis: axis.index,
                        detail: "Reference point in local whole blocks inside the clipboard. Align this point with the destination when placing the fragment."
                    )
                    .disabled(reason: editing.clipboard == nil ? "Copy a selection before choosing its anchor" : nil)
                }
                Text("blocks").font(Appearance.note)
            }
        }
    }

    @ViewBuilder private var feedback: some View {
        if !editing.statusModel.fileMessage.isEmpty { PanelNote(editing.statusModel.fileMessage).textSelection(.enabled) }
    }

    private func anchor(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { editing.clipboardAnchor[axis] }, set: { editing.clipboardAnchor = editing.clipboardAnchor.replacing(axis, with: $0) })
    }
}
