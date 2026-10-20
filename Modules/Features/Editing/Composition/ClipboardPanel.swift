import Editing
import PixelUI
import Voxel
import Minecraft
import Formats
import WorldModel
import SwiftUI

struct ClipboardPanel: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    @State private var optionsShown = false
    var showsActions = true

    init(editing: EditingSession,showsActions: Bool = true) { self.editing = editing; placing = editing.placement; self.showsActions = showsActions }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            if showsActions { HStack(spacing: 4) {
                Button { editing.copy() } label: { ToolLabel("Copy",.copy) }
                    .disabled(editing.selection == nil && editing.virtualStructure == nil)
                    .hoverHint("Copy the current selection (⌘C)")
                Button { editing.paste(followCursor: true) } label: { ToolLabel("Paste",.paste) }
                    .disabled(editing.clipboard == nil)
                    .hoverHint("Place the clipboard contents (⌘V)")
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil) }
            if let clipboard = editing.clipboard {
                DisclosureGroup("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
                    Button("Restore selection") { editing.restoreCopiedSelection() }
                        .disabled(!editing.canRestoreCopiedSelection)
                        .hoverHint("Select the original copied area again. This does not paste or change blocks.")
                    Button("Paste at original position") { editing.pasteAtOriginalPosition() }
                        .disabled(editing.originalPasteUnavailable != nil)
                        .hoverHint("Paste at original position\nPreview one complete copy at its original lower corner. Apply accepts it."
                            + (editing.originalPasteUnavailable.map { "\nUnavailable: "+$0 } ?? ""))
                    if clipboard.dataVersion < MinecraftTarget.dataVersion {
                        let restriction = JavaTranslation.upgradeRestriction(clipboard)
                        Button("Upgrade to Java \(MinecraftTarget.name)") { editing.upgradeClipboard() }
                            .disabled(editing.fileBusy || restriction != nil)
                        if let restriction { PanelNote(restriction) }
                    }
                    HStack {
                        Picker("Axis",selection: $editing.transformAxis) {
                            ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                        }.frame(width: 104)
                        Button("Rotate 90°") { editing.transform(mirror: false) }
                        Button("Mirror") { editing.transform(mirror: true) }
                            .hoverHint("Reflect across the selected axis. Y flips top and bottom; X or Z flips horizontally.")
                    }
                    Text(editing.pasteOptions.summary).font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                    HStack(spacing: 4) {
                        Button("Paste with options") { editing.paste(usingOptions: true) }.disabled(editing.preview != nil || editing.isStamping)
                        Button("Options…") { optionsShown = true }.disabled(editing.isStamping)
                            .hintPopover(isPresented: $optionsShown) { PasteOptionsEditor(editing: editing) { optionsShown = false } }
                    }.buttonStyle(PixelButtonStyle(expands: true))
                    PanelNote("Paste (⌘V) starts with one complete copy. Copies and Step apply only to Paste with options; Duplicate places copies with clicks.")
                    Button("Export clipboard…") { editing.exportStructure() }.disabled(editing.fileBusy)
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

    init(editing: EditingSession,dismiss: @escaping () -> Void) {
        self.editing = editing; self.dismiss = dismiss
        _options = State(initialValue: editing.pasteOptions)
    }

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            Text("Paste options").font(Appearance.body)
            Toggle("Include air",isOn: $options.includeAir)
                .hoverHint("Include air\nClear destination blocks where the copied area contains air. Ignore air keeps those destination blocks.")
            Stepper("Copies: \(options.copies)",value: $options.copies,in: 1...EditLimits.copies)
            HStack(spacing: 4) {
                Text("Step")
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    TextField(axis.rawValue,value: step(axis),formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                        .accessibilityLabel("Copy step "+axis.rawValue)
                }
            }
            Text("Destination filter").font(Appearance.note)
            TextField("All destination blocks",text: $options.filter).modifier(PixelTextFieldAppearance())
            PanelNote("A filter limits which existing destination blocks can change. It does not choose materials from the copy. Copies and Step do not affect Duplicate.")
            Toggle("Keep placing after Apply",isOn: $options.keepPlacing)
            if let error { PanelNote(error) }
            HStack(spacing: 4) {
                Button(editing.preview == nil ? "Use options" : "Update preview") {
                    do { try editing.updatePasteOptions(options); dismiss() }
                    catch { self.error = error.localizedDescription; editing.fail(error) }
                }
                Button("Reset options") { editing.resetPasteOptions(); options = editing.pasteOptions; error = nil }
            }.buttonStyle(PixelButtonStyle(expands: true))
            PanelNote("Ordinary Paste (⌘V) always starts with default options. Apply accepts only the preview shown in the scene.")
        }.padding(8).frame(width: 320).background(Appearance.paper)
    }

    private func step(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { options.step[axis.index] },set: { options.step[axis.index] = $0 })
    }
}
