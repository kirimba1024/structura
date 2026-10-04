import SwiftUI

struct SelectionBoundsPanel: View {
    static let height = Appearance.controlHeight*4+12
    @ObservedObject var editing: EditingSession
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
                    .textFieldStyle(PixelTextFieldStyle()).frame(width: 64)
                    .onChange(of: step) { _,value in step = min(1_000_000,max(1,value)) }
                if let pick {
                    Button("Pick") { editing.pickingCorner = second; pick() }
                        .help("Set this corner by clicking a block")
                }
            }
            ForEach(0..<3,id: \.self) { axis in
                HStack(spacing: 4) {
                    Text(["X","Y","Z"][axis]).foregroundStyle(Appearance.axes[axis]).frame(width: 20)
                    Button("−") { editing.shiftCorner(second: second,axis: axis,by: -step) }.frame(width: 32)
                    TextField("Coordinate",value: coordinate(axis),formatter: Formatter.blockCoordinate)
                        .textFieldStyle(PixelTextFieldStyle()).font(Appearance.note.monospaced())
                        .accessibilityLabel("Corner \(second ? "B" : "A") \(["X","Y","Z"][axis])")
                    Button("+") { editing.shiftCorner(second: second,axis: axis,by: step) }.frame(width: 32)
                }
            }
        }.frame(height: Self.height).buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
    }

    private func coordinate(_ axis: Int) -> Binding<Int> {
        Binding(get: {
            let point = (second ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition(x: 0,y: 0,z: 0)
            return [point.x,point.y,point.z][axis]
        },set: { editing.setCornerCoordinate($0,second: second,axis: axis) })
    }
}
