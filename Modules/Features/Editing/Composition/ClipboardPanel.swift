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
                        disabledReason: editing.copyUnavailable
                    ) { session.copySelection() }
                    IconActionButton(
                        CommandIcon.paste.symbol, title: "Paste · ⌘V",
                        detail: "Choose a position for an independent clipboard copy. " + placementAcceptance,
                        disabledReason: session.availableClipboard != nil ? nil : "Copy a selection or import a structure first"
                    ) { session.pasteClipboard() }
                    IconActionButton(
                        CommandIcon.structures.symbol, title: "Structures…",
                        detail:
                            "Browse saved structures or choose Paste file to place an independent copy. " + placementAcceptance
                    ) { session.workshop.browseCollection() }
                }.buttonStyle(PixelButtonStyle(expands: true)).disabled(
                    reason: editing.busy ? "Wait for the current edit to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
            }
            if let clipboard = session.availableClipboard {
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
                            detail: "Place clipboard copies from the original lower corner, using the current Paste options. " + placementAcceptance,
                            disabledReason: session.originalClipboardPasteUnavailable
                        ) { session.pasteClipboard(atOriginalPosition: true) }
                        if clipboard.dataVersion < MinecraftTarget.dataVersion {
                            let restriction = JavaTranslation.upgradeRestriction(clipboard)
                            IconActionButton(
                                "arrow.up.circle", title: "Upgrade to Java \(MinecraftTarget.name)", detail: "Translate the clipboard to this Java version.",
                                disabledReason: restriction ?? (editing.fileBusy ? "Wait for the current file operation." : nil)
                            ) { session.upgradeClipboard() }
                        }
                    }
                    PixelActionGroup {
                        IconActionButton(
                            CommandIcon.pasteOptions.symbol, title: "Paste options…",
                            detail: "Open clipboard copy count, step and destination filter. Opening the form does not change the document."
                        ) { session.openPasteOptions(for: .clipboard) }
                        IconActionButton(
                            CommandIcon.exportStructure.symbol, title: "Export clipboard…",
                            detail: "Write the clipboard contents to a separate structure file. The source document stays unchanged."
                        ) { session.exportClipboard() }.disabled(reason: editing.fileBusy ? "Wait for the current file operation to finish" : nil)
                    }.buttonStyle(PixelButtonStyle(expands: true))
                }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : nil)
            }
        }
    }

    private var placementAcceptance: String {
        editing.brushModel.applyImmediately
            ? "Immediate accepts placement in memory; Undo restores the previous contents. Save writes the file."
            : "Preview waits for Apply; Undo restores an accepted placement. Save writes the file."
    }
}

struct PasteOptionsEditor: View {
    let editing: EditingSession
    let dismiss: () -> Void
    let maximumHeight: CGFloat
    @State private var accept: @MainActor () -> Bool
    @State private var input: PasteOptionsInput
    @State private var target: PasteOptionsTarget
    @State private var hasEntities: Bool
    @State private var targetTitle: String
    @State private var error: String?
    @State private var acceptedInput: PasteOptionsInput?

    init(
        editing: EditingSession, source: PasteOptionsSource? = nil, maximumHeight: CGFloat = 420,
        accept: @escaping @MainActor () -> Bool = { true }, dismiss: @escaping () -> Void
    ) {
        self.editing = editing
        self.dismiss = dismiss
        self.maximumHeight = maximumHeight
        _accept = State(initialValue: accept)
        let source = source ?? editing.pasteOptionsTarget.source
        _input = State(initialValue: editing.pasteOptionsInput(for: source))
        _target = State(initialValue: editing.pasteOptionsTarget(for: source))
        _hasEntities = State(initialValue: editing.pasteOptionsClipboard(for: source)?.entities?.isEmpty == false)
        let title =
            source == .clipboard
            ? editing.clipboard.map { "Clipboard · \($0.size.x) × \($0.size.y) × \($0.size.z)" } ?? "Clipboard"
            : "Paint · " + editing.placementName
        _targetTitle = State(initialValue: title)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            actions.padding(Appearance.panelPadding)
            Rectangle().fill(Appearance.muted).frame(height: 1)
            ContentSizedScrollView(maximumHeight: max(Appearance.controlHeight, maximumHeight - Appearance.controlHeight - Appearance.panelPadding * 2 - 1)) {
                VStack(alignment: .leading, spacing: Appearance.grid * 2) {
                    Text(targetTitle).font(Appearance.note)
                    transforms
                    if hasEntities {
                        HStack(spacing: Appearance.grid * 2) {
                            Toggle("Blocks", isOn: $input.blocks).accessibilityLabel("Place blocks")
                                .hoverHint("Place blocks\nInclude blocks and their saved data when these options are accepted.")
                                .disabled(reason: input.creatures ? nil : "Keep blocks or entities enabled")
                            Toggle("Entities", isOn: $input.creatures).accessibilityLabel("Place entities")
                                .hoverHint("Place entities\nInclude creatures, vehicles, dropped items and passengers when these options are accepted.")
                                .disabled(reason: input.blocks ? nil : "Keep blocks or entities enabled")
                        }.toggleStyle(PixelToggleStyle())
                    }
                    HStack(spacing: Appearance.grid) {
                        Toggle("Include air", isOn: $input.options.includeAir).toggleStyle(PixelToggleStyle())
                            .hoverHint("Include air\nClear destination blocks where the copy contains air.")
                        Text("Copies").font(Appearance.note)
                        PixelIntegerField(
                            "Copies", value: $input.options.copies, range: 1...EditLimits.copies,
                            detail: "Total copies, including the first. For 128 additional layers, use 129 copies and a one-block step."
                        ).frame(width: 64)
                    }
                    if input.options.copies > 1 {
                        HStack(spacing: Appearance.grid) {
                            Text("Step").font(Appearance.note)
                            ForEach(BlockAxis.allCases, id: \.self) { axis in
                                PixelIntegerField(
                                    "Copy step", value: step(axis), range: CoordinateLimits.horizontal, axis: axis.index,
                                    detail: "Offset between repeated copies in whole blocks. Use options accepts the complete input.")
                            }
                            Text("blocks").font(Appearance.note)
                        }
                    } else {
                        HStack(spacing: Appearance.grid) {
                            Text("Spacing").font(Appearance.note)
                            PixelIntegerField(
                                "Copy spacing", value: $input.spacing, range: 1...512,
                                detail: "Distance between copies while dragging, in blocks. Use options accepts this distance."
                            ).frame(width: 64)
                            Text("blocks").font(Appearance.note)
                        }
                    }
                    BlockConditionsPanel(expression: $input.options.filter, materials: editing.exportMaterials, title: "Paste destination blocks")
                    PanelNote(
                        target.source == .clipboard
                            ? "Use options prepares the next Paste. Closing discards any further unaccepted changes."
                            : "Use options accepts the settings. Closing discards any further unaccepted changes.")
                    if let error = error ?? editing.statusModel.actionError { PanelNote(error).foregroundStyle(.red) }
                    if acceptedInput == input, error == nil, editing.statusModel.actionError == nil { PanelNote("Options accepted") }
                }.padding(Appearance.panelPadding)
            }
        }.frame(width: Appearance.panelWidth).background(Appearance.paper).onExitCommand(perform: dismiss)
            .disabled(reason: unavailable)
    }

    private var transforms: some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            HStack(spacing: Appearance.grid) {
                Text("Rotate").font(Appearance.note)
                PixelPicker(title: "Rotation axis", selection: $input.rotationAxis, values: BlockAxis.allCases)
                    .hoverHint("Rotation axis\nChoose the axis for the next staged quarter turn.")
                IconActionButton(
                    CommandIcon.rotate.symbol, title: "Rotate copy 90°", detail: "Add a quarter turn to this form. Use options prepares the result."
                ) {
                    input.transforms.append(.init(axis: input.rotationAxis, mirror: false))
                }
            }
            HStack(spacing: Appearance.grid) {
                Text("Mirror").font(Appearance.note)
                PixelPicker(title: "Mirror axis", selection: $input.mirrorAxis, values: BlockAxis.allCases)
                    .hoverHint("Mirror axis\nChoose the axis for the next staged reflection.")
                IconActionButton(CommandIcon.mirror.symbol, title: "Mirror copy", detail: "Add a reflection to this form. Use options prepares the result.") {
                    input.transforms.append(.init(axis: input.mirrorAxis, mirror: true))
                }
            }
            if !input.transforms.isEmpty { PanelNote("\(input.transforms.count) transformations · Use options prepares this orientation") }
        }.disabled(reason: input.transforms.count >= 256 ? "Use or reset these transformations before adding more" : nil)
    }

    private var actions: some View {
        HStack(spacing: Appearance.grid) {
            TextActionButton(
                target.source == .clipboard || editing.preview == nil ? "Use options" : "Update preview",
                detail: target.source == .clipboard
                    ? "Prepare these clipboard options for the next Paste. The current Paint content stays unchanged."
                    : "Validate and prepare every setting in this form together. Apply accepts only the resulting scene preview."
            ) {
                do {
                    error = nil
                    let submitted = input
                    try editing.preparePasteOptions(input, target: target, accept: { accept() && input == submitted }) {
                        target = editing.pasteOptionsTarget(for: target.source)
                        input = editing.pasteOptionsInput(for: target.source)
                        acceptedInput = input
                    }
                } catch { self.error = error.localizedDescription }
            }.frame(minWidth: 124, alignment: .leading)
            IconActionButton(
                "arrow.counterclockwise", title: "Reset options", detail: "Reset this form's pending input. Use options accepts the defaults."
            ) {
                input = editing.pasteOptionsInput(for: target.source, reset: true)
                error = nil
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private var unavailable: String? {
        if editing.busy || editing.fileBusy { return "Wait for the current operation to finish" }
        if !accept() { return "The copy changed; reopen Paste options" }
        if target != editing.pasteOptionsTarget(for: target.source) || editing.pasteOptionsClipboard(for: target.source) == nil {
            return "The copy changed; reopen Paste options"
        }
        return nil
    }

    private func step(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: { input.options.step[axis.index] }, set: { input.options.step[axis.index] = $0 })
    }
}
