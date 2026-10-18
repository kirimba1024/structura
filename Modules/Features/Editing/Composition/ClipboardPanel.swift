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
                    Toggle("Include air",isOn: $editing[dynamicMember: \.materialModel.includeAir]).disabled(editing.preview != nil || editing.isStamping)
                    Toggle("Keep placing after Apply",isOn: $editing.keepPlacing).disabled(editing.isStamping)
                    Stepper("Copies: \(editing.repeatCount)",value: $editing.repeatCount,in: 1...EditLimits.copies).disabled(editing.preview != nil || editing.isStamping)
                    HStack {
                        Text("Step")
                        TextField("X",value: $editing.stepX,formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                        TextField("Y",value: $editing.stepY,formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                        TextField("Z",value: $editing.stepZ,formatter: Formatter.blockCoordinate).modifier(PixelTextFieldAppearance())
                    }.disabled(editing.preview != nil || editing.isStamping)
                    PanelNote("Copies and Step apply to Paste. Duplicate places copies with clicks or dragging. Move transfers every selected block.")
                    Button("Export clipboard…") { editing.exportStructure() }.disabled(editing.fileBusy)
                }.disabled(editing.busy)
            }
        }
    }

}
