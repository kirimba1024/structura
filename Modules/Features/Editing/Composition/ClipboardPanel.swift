import DataUI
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
                        CommandIcon.copy.symbol, title: "Copy · ⌘C", detail: "Keep the current selection on the clipboard. The original stays unchanged.",
                        disabledReason: editing.selection != nil || editing.virtualStructure != nil ? nil : "Select blocks or a region first"
                    ) { session.copySelection() }
                    IconActionButton(
                        CommandIcon.paste.symbol, title: "Paste · ⌘V",
                        detail: "Place an independent clipboard copy with a cursor preview. Apply accepts it; Undo reverses placement.",
                        disabledReason: session.availableClipboard != nil ? nil : "Copy a selection or import a structure first"
                    ) { session.pasteClipboard() }
                    IconActionButton(
                        "square.and.arrow.down", title: "Import structure",
                        detail:
                            "Choose a structure file and place an independent copy in the current document. Apply accepts placement; Undo restores the previous contents."
                    ) { session.importClipboard() }
                }.buttonStyle(PixelButtonStyle(expands: true)).disabled(
                    reason: editing.busy ? "Wait for the current edit to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
            }
            if let clipboard = editing.clipboard {
                Section("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
                    PixelActionGroup {
                        IconActionButton(
                            CommandIcon.restoreSelection.symbol, title: "Restore selection",
                            detail: "Select the original copied area again. This does not paste or change blocks."
                        ) { session.restoreCopiedSelection() }
                        .disabled(
                            reason: session.canRestoreCopiedSelection
                                ? nil
                                : editing.preview != nil ? "Apply or cancel the current preview first" : "The copied area is not available in this document")
                        IconActionButton(
                            CommandIcon.paste.symbol, title: "Paste at original position",
                            detail: "Preview a complete clipboard copy at its original lower corner. Apply accepts it; the original contents stay unchanged.",
                            disabledReason: session.originalClipboardPasteUnavailable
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
                        ) { session.pasteClipboard(usingOptions: true) }.disabled(
                            reason: editing.preview != nil ? "Apply or cancel the current preview first" : nil)
                        IconActionButton(
                            CommandIcon.pasteOptions.symbol, title: "Paste options…",
                            detail: "Open clipboard copy count, step and destination filter. Opening the form does not change the document."
                        ) { session.openCopyOptions() }
                        IconActionButton(
                            CommandIcon.exportStructure.symbol, title: "Export clipboard…",
                            detail: "Write the clipboard contents to a separate structure file. The source document stays unchanged."
                        ) { editing.exportStructure() }.disabled(reason: editing.fileBusy ? "Wait for the current file operation to finish" : nil)
                    }.buttonStyle(PixelButtonStyle(expands: true))
                }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : nil)
            }
        }
    }

}

struct PasteOptionsEditor: View {
    let editing: EditingSession
    let dismiss: () -> Void
    let maximumHeight: CGFloat
    let copyControls: AnyView?
    @State private var options: PasteOptions
    @State private var error: String?

    init(editing: EditingSession, maximumHeight: CGFloat = 420, copyControls: AnyView? = nil, dismiss: @escaping () -> Void) {
        self.editing = editing
        self.dismiss = dismiss
        self.maximumHeight = maximumHeight
        self.copyControls = copyControls
        _options = State(initialValue: editing.pasteOptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            actions.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(Appearance.controlHeight, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                    if let copyControls { copyControls }
                    HStack(spacing: Appearance.grid) {
                        Toggle("Include air", isOn: $options.includeAir).toggleStyle(PixelToggleStyle())
                            .hoverHint("Include air\nClear destination blocks where the copy contains air.")
                        if !editing.isStamping {
                            Text("Copies").font(Appearance.note)
                            PixelIntegerField(
                                "Copies", value: $options.copies, range: 1...EditLimits.copies,
                                detail: "Number of repeated copies. Step sets the offset between copies."
                            ).frame(width: 64)
                        }
                    }
                    if !editing.isStamping, options.copies > 1 {
                        HStack(spacing: Appearance.grid) {
                            Text("Step").font(Appearance.note)
                            ForEach(BlockAxis.allCases, id: \.self) { axis in
                                PixelIntegerField(
                                    "Copy step", value: step(axis), range: CoordinateLimits.horizontal, axis: axis.index,
                                    detail: "Offset between repeated copies in whole blocks. Accepting options updates the current preview.")
                            }
                            Text("blocks").font(Appearance.note)
                        }
                    }
                    BlockConditionsPanel(
                        expression: $options.filter, materials: editing.exportMaterials,
                        title: "Paste destination blocks")
                    if let error { PanelNote(error).foregroundStyle(.red) }
                }.padding(Appearance.panelPadding)
            }
        }.frame(width: Appearance.panelWidth).background(Appearance.paper).onExitCommand(perform: dismiss)
    }

    private var actions: some View {
        HStack(spacing: Appearance.grid) {
            TextActionButton(
                editing.preview == nil ? "Use options" : "Update preview",
                detail: "Validate these clipboard options and update the preview. This changes no document blocks until placement is accepted."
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
        }.frame(maxWidth: .infinity, alignment: .leading)
            .disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil)
            .hoverHint("Paste options\nOrdinary Paste (⌘V) starts with default options. Apply accepts only the preview shown in the scene.")
    }

    private func step(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { options.step[axis.index] }, set: { options.step[axis.index] = $0 })
    }
}
