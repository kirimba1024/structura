import SwiftUI

struct PointerTools: View {
    @ObservedObject var editing: EditingSession
    @ObservedObject var placing: PlacementSession

    init(editing: EditingSession) { self.editing = editing; placing = editing.placement }

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                ForEach(PointerTool.allCases,id: \.self) { tool in
                    Button { editing.stopStamping(); editing.pointerTool = tool } label: {
                        ToolLabel(tool.rawValue,tool == .select ? .select : tool == .paint ? .fill : .erase)
                    }.buttonStyle(PixelButtonStyle(expands: true,selected: editing.pointerTool == tool && !editing.isStamping))
                }
            }.buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
            if editing.pointerTool != .select {
                Stepper("Brush radius: \(editing.brushRadius)",value: $editing.brushRadius,in: 0...16).disabled(editing.strokeActive)
                Toggle("Round brush",isOn: $editing.roundBrush).disabled(editing.strokeActive)
                if editing.selection == nil {
                    TextField("Block: minecraft:stone",text: $editing.blockIdentifier).textFieldStyle(PixelTextFieldStyle())
                }
                PanelNote("Drag over blocks, release to preview, then Apply. One Undo reverses the whole stroke.")
            }
            if editing.selection == nil && editing.structure != nil {
                Button("Select whole structure") { editing.selectDocument() }.disabled(editing.busy)
            }
        }
    }

}
