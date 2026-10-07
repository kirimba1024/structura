import SwiftUI

struct ClipboardPanel: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession

    init(editing: EditingSession) { self.editing = editing; placing = editing.placement }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Button { editing.paste(followCursor: true) } label: { ToolLabel("Paste",.paste) }
                Button { editing.paste(stamping: true,followCursor: true) } label: { ToolLabel("Duplicate",.copy) }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.clipboard == nil || editing.busy || editing.preview != nil)
            if let clipboard = editing.clipboard {
                DisclosureGroup("Clipboard · \(clipboard.size.x) × \(clipboard.size.y) × \(clipboard.size.z)") {
                    if clipboard.dataVersion < 3955 { Button("Upgrade to Java 1.21.1") { editing.upgradeClipboard() }.disabled(editing.fileBusy) }
                    HStack {
                        Picker("Axis",selection: $editing.transformAxis) {
                            ForEach(BlockAxis.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                        }.frame(width: 104)
                        Button("Rotate 90°") { editing.transform(mirror: false) }
                        Button("Mirror") { editing.transform(mirror: true) }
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
