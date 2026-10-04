import SwiftUI

struct ClipboardPanel: View {
    @ObservedObject var editing: EditingSession

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Button { editing.paste(followCursor: true) } label: { ToolLabel("Paste",.paste) }
                Button { editing.paste(stamping: true,followCursor: true) } label: { ToolLabel("Stamp",.stamp) }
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
                    Toggle("Include air",isOn: $editing.includeAir).disabled(editing.preview != nil)
                    Toggle("Keep placing after Apply",isOn: $editing.keepPlacing)
                    Stepper("Copies: \(editing.repeatCount)",value: $editing.repeatCount,in: 1...64).disabled(editing.preview != nil)
                    HStack {
                        Text("Step")
                        TextField("X",value: $editing.stepX,formatter: Formatter.blockCoordinate).textFieldStyle(PixelTextFieldStyle())
                        TextField("Y",value: $editing.stepY,formatter: Formatter.blockCoordinate).textFieldStyle(PixelTextFieldStyle())
                        TextField("Z",value: $editing.stepZ,formatter: Formatter.blockCoordinate).textFieldStyle(PixelTextFieldStyle())
                    }.disabled(editing.preview != nil)
                    PanelNote("Step X / Y / Z is the offset between copies. Move always transfers every selected block.")
                    Button("Export clipboard…") { editing.exportStructure() }.disabled(editing.fileBusy)
                }.disabled(editing.busy)
            }
        }
    }

}
