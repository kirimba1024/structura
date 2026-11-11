import Editing
import Formats
import Minecraft
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct ClipboardPanel: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    let session: DocumentSession
    @State private var optionsShown = false
    var showsActions = true

    init(editing: EditingSession, session: DocumentSession, showsActions: Bool = true) {
        self.editing = editing
        self.session = session
        placing = editing.placement
        self.showsActions = showsActions
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if showsActions {
                PixelActionGroup {
                    IconActionButton(
                        "doc.on.doc", title: "Copy · ⌘C", detail: "Keep the current selection on the clipboard. The original stays unchanged.",
                        enabled: editing.selection != nil || editing.virtualStructure != nil
                    ) { session.copySelection() }
                    IconActionButton(
                        "doc.on.clipboard", title: "Paste · ⌘V",
                        detail: "Place an independent clipboard copy with a cursor preview. Apply accepts it; Undo reverses placement.",
                        enabled: editing.clipboard != nil
                    ) { session.pasteClipboard() }
                    IconActionButton(
                        "square.and.arrow.down", title: "Import structure",
                        detail:
                            "Choose a structure file and place an independent copy in the current document. Apply accepts placement; Undo restores the previous contents."
                    ) { session.importClipboard() }
                }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
            }
            if let clipboard = editing.clipboard {
                DisclosureGroup("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
                    PixelActionGroup {
                        IconActionButton(
                            "selection.pin.in.out", title: "Restore selection",
                            detail: "Select the original copied area again. This does not paste or change blocks."
                        ) { session.restoreCopiedSelection() }
                        .disabled(!editing.canRestoreCopiedSelection)
                        IconActionButton(
                            "doc.on.clipboard", title: "Paste at original position",
                            detail: "Preview a complete clipboard copy at its original lower corner. Apply accepts it; the original contents stay unchanged.",
                            disabledReason: editing.originalPasteUnavailable
                        ) { session.pasteClipboard(atOriginalPosition: true) }
                        if clipboard.dataVersion < MinecraftTarget.dataVersion {
                            let restriction = JavaTranslation.upgradeRestriction(clipboard)
                            IconActionButton(
                                "arrow.up.circle", title: "Upgrade to Java \(MinecraftTarget.name)", detail: "Translate the clipboard to this Java version.",
                                disabledReason: restriction ?? (editing.fileBusy ? "Wait for the current file operation." : nil)
                            ) { editing.upgradeClipboard() }
                        }
                    }
                    PlacementSettings(editing: editing).transforms
                    PixelActionGroup {
                        IconActionButton(
                            "doc.on.clipboard", title: "Paste with options",
                            detail: "Preview clipboard copies using Copies, Step and the destination filter. Ordinary Paste uses default options."
                        ) { session.pasteClipboard(usingOptions: true) }.disabled(editing.preview != nil || editing.isStamping)
                        IconActionButton(
                            "slider.horizontal.3", title: "Paste options…",
                            detail: "Open clipboard copy count, step and destination filter. Opening the form does not change the document."
                        ) { optionsShown = true }.disabled(editing.isStamping)
                            .hintPopover(isPresented: $optionsShown) { PasteOptionsEditor(editing: editing) { optionsShown = false } }
                        IconActionButton(
                            "square.and.arrow.up", title: "Export clipboard…",
                            detail: "Write the clipboard contents to a separate structure file. The source document stays unchanged."
                        ) { editing.exportStructure() }.disabled(editing.fileBusy)
                    }.buttonStyle(PixelButtonStyle(expands: true))
                }.disabled(editing.busy)
            }
        }
    }

}

struct PasteOptionsEditor: View {
    let editing: EditingSession
    let dismiss: () -> Void
    @State private var options: PasteOptions
    @State private var error: String?

    init(editing: EditingSession, dismiss: @escaping () -> Void) {
        self.editing = editing
        self.dismiss = dismiss
        _options = State(initialValue: editing.pasteOptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Paste options").font(Appearance.body)
            HStack(spacing: 4) {
                PixelIconToggle(
                    "square.dashed", title: "Include air", detail: "Clear destination blocks where the copy contains air.", isOn: $options.includeAir)
                if !editing.isStamping {
                    PixelIntegerField(
                        "Copies", value: $options.copies, range: 1...EditLimits.copies,
                        detail: "Number of repeated copies. Step sets the offset between copies."
                    ).frame(width: 64)
                }
            }
            if !editing.isStamping {
                HStack(spacing: 4) {
                    ForEach(BlockAxis.allCases, id: \.self) { axis in
                        TextField("", value: step(axis), formatter: Formatter.blockCoordinate)
                            .modifier(
                                PixelTextFieldAppearance(
                                    axis: axis.index, title: "Copy step",
                                    detail: "Offset between repeated copies in whole blocks. The current preview changes only when you accept these options."))
                    }
                }
            }
            TextField("All destination blocks", text: $options.filter).modifier(PixelTextFieldAppearance())
                .hoverHint(
                    "Destination filter\nLimit which existing destination blocks can change. This does not choose materials from the copy. Copies and Step do not affect Duplicate."
                )
            if let error { PanelNote(error) }
            PixelActionGroup {
                IconActionButton(
                    "checkmark", title: editing.preview == nil ? "Use options" : "Update preview",
                    detail: "Validate these clipboard placement options and update the preview. The document changes only when placement is accepted."
                ) {
                    do {
                        try editing.updatePasteOptions(options)
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                        editing.fail(error)
                    }
                }
                IconActionButton(
                    "arrow.counterclockwise", title: "Reset options",
                    detail: "Reset clipboard placement options to defaults. The document and source clipboard stay unchanged."
                ) {
                    editing.resetPasteOptions()
                    options = editing.pasteOptions
                    error = nil
                }
            }.buttonStyle(PixelButtonStyle(expands: true))
                .hoverHint("Paste options\nOrdinary Paste (⌘V) starts with default options. Apply accepts only the preview shown in the scene.")
        }.padding(8).frame(width: 320).background(Appearance.paper)
    }

    private func step(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { options.step[axis.index] }, set: { options.step[axis.index] = $0 })
    }
}
