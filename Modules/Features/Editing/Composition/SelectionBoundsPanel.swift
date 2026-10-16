import Editing
import PixelUI
import Voxel
import Meshing
import WorldModel
import SwiftUI

struct SelectionBoundsPanel: View {
    static let height = Appearance.controlHeight*4+12
    @Bindable var editing: EditingSession
    @State private var second = false
    @State private var step = 1
    @State private var adjusting = false
    var pick: (() -> Void)?
    var compact = false

    var body: some View {
        Group {
            if compact { compactBounds }
            else { fullBounds }
        }.disabled(editing.busy || editing.preview != nil)
    }

    private var compactBounds: some View {
        VStack(spacing: 4) {
            ForEach(editing.cornerA == editing.cornerB || editing.cornerB == nil ? [false] : [false,true],id: \.self) { corner in
                HStack(spacing: 4) {
                    Button(corner ? "B" : "A") { editing.selectionModel.pickingCorner = corner; pick?() }
                        .frame(width: 28).help("Pick corner \(corner ? "B" : "A") in the scene")
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        Text(axis.rawValue).foregroundStyle(Appearance.axes[axis.index]).font(Appearance.note)
                        TextField(axis.rawValue,value: coordinate(axis,corner: corner),formatter: Formatter.blockCoordinate)
                            .modifier(PixelTextFieldAppearance()).font(Appearance.note.monospaced())
                            .accessibilityLabel("Corner \(corner ? "B" : "A") \(axis.rawValue)")
                    }
                    if !corner {
                        Button { adjusting = true } label: { Image(systemName: "slider.horizontal.3") }
                            .buttonStyle(.plain).frame(width: 24,height: 28).help("Adjust corners and step")
                            .accessibilityLabel("Adjust corners and step")
                            .popover(isPresented: $adjusting) { SelectionBoundsPanel(editing: editing,pick: pick).padding(12).frame(width: 320).background(Appearance.paper) }
                    } else { Color.clear.frame(width: 24,height: 28) }
                }
            }
        }
    }

    private var fullBounds: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                ForEach([false,true],id: \.self) { corner in
                    Button(corner ? "B" : "A") { second = corner }
                        .buttonStyle(PixelButtonStyle(selected: second == corner)).frame(width: 36)
                        .help(corner ? "Adjust the second corner" : "Adjust the first corner")
                }
                Spacer(minLength: 4)
                Text("Step").font(Appearance.note)
                TextField("Step",value: $step,formatter: Formatter.blockCoordinate)
                    .modifier(PixelTextFieldAppearance()).frame(width: 64)
                    .onChange(of: step) { _,value in step = min(1_000_000,max(1,value)) }
                if let pick {
                    Button("Pick") { editing.selectionModel.pickingCorner = second; pick() }
                        .help("Set this corner by clicking a block")
                }
            }
            ForEach(BlockAxis.allCases,id: \.self) { axis in
                HStack(spacing: 4) {
                    Text(axis.rawValue).foregroundStyle(Appearance.axes[axis.index]).frame(width: 20)
                    Button("−") { editing.shiftCorner(second: second,axis: axis,by: -step) }.frame(width: 32)
                    TextField("Coordinate",value: coordinate(axis),formatter: Formatter.blockCoordinate)
                        .modifier(PixelTextFieldAppearance()).font(Appearance.note.monospaced())
                        .accessibilityLabel("Corner \(second ? "B" : "A") \(axis.rawValue)")
                    Button("+") { editing.shiftCorner(second: second,axis: axis,by: step) }.frame(width: 32)
                }
            }
        }.frame(height: Self.height).buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
    }

    private func coordinate(_ axis: BlockAxis,corner: Bool? = nil) -> Binding<Int> {
        Binding(get: {
            let point = ((corner ?? second) ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition.zero
            return point[axis]
        },set: { editing.setCornerCoordinate($0,second: corner ?? second,axis: axis) })
    }
}
