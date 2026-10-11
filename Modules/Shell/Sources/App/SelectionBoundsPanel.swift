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
    var pick: (() -> Void)?

    var body: some View {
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

    private func coordinate(_ axis: BlockAxis) -> Binding<Int> {
        Binding(get: {
            let point = (second ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition.zero
            return point[axis]
        },set: { editing.setCornerCoordinate($0,second: second,axis: axis) })
    }
}
