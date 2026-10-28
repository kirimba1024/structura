import Editing
import PixelUI
import Voxel
import Meshing
import WorldModel
import SwiftUI

struct SelectionBoundsPanel: View {
    static let height = Appearance.controlHeight*3+Appearance.grid*2
    @Bindable var editing: EditingSession
    @State private var second = false
    @State private var step = 1
    var pick: (() -> Void)?
    var compact = false
    var showsCoordinates = true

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
                        .frame(width: 28).hoverHint("Pick corner \(corner ? "B" : "A") in the scene")
                    ForEach(BlockAxis.allCases,id: \.self) { axis in
                        TextField("",value: coordinate(axis,corner: corner),formatter: Formatter.blockCoordinate)
                            .modifier(PixelTextFieldAppearance(axis: axis.index,title: "Corner \(corner ? "B" : "A")",detail: "Set the selection boundary in whole blocks. This changes the selection, not its contents.")).font(Appearance.note.monospaced())
                    }
                }
            }
        }
    }

    private var fullBounds: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                Text("Corner").font(Appearance.note)
                ForEach([false,true],id: \.self) { corner in
                    Button(corner ? "B" : "A") { second = corner }
                        .buttonStyle(PixelButtonStyle(selected: second == corner)).frame(width: 36)
                        .hoverHint(corner ? "Adjust the second corner" : "Adjust the first corner")
                }
                Spacer(minLength: 4)
                Text("Step (blocks)").font(Appearance.note)
                TextField("",value: $step,formatter: Formatter.blockCoordinate)
                    .modifier(PixelTextFieldAppearance()).frame(width: 64)
                    .accessibilityLabel("Selection step").hoverHint("Selection step\nSet how many whole blocks the corner adjustment buttons move the selection boundary.")
                    .onChange(of: step) { _,value in step = min(1_000_000,max(1,value)) }
            }
            HStack(spacing: Appearance.grid) {
                ForEach(BlockAxis.allCases,id: \.self) { axis in
                    VStack(spacing: Appearance.grid) {
                        if showsCoordinates { TextField("",value: coordinate(axis),formatter: Formatter.blockCoordinate)
                            .modifier(PixelTextFieldAppearance(axis: axis.index,title: "Corner \(second ? "B" : "A")",detail: "Set the selection boundary in whole blocks. This changes the selection, not its contents.")).font(Appearance.note.monospaced())
                        }
                        HStack(spacing: Appearance.grid) {
                            IconActionButton("minus",title: "Decrease "+axis.rawValue,detail: "Move the selected corner by −\(step) blocks along "+axis.rawValue+". The selected blocks stay unchanged.") { editing.shiftCorner(second: second,axis: axis,by: -step) }
                            IconActionButton("plus",title: "Increase "+axis.rawValue,detail: "Move the selected corner by \(step) blocks along "+axis.rawValue+". The selected blocks stay unchanged.") { editing.shiftCorner(second: second,axis: axis,by: step) }
                        }
                    }
                }
            }
        }.frame(height: showsCoordinates ? Self.height : Appearance.controlHeight*2+Appearance.grid).buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.preview != nil)
    }

    private func coordinate(_ axis: BlockAxis,corner: Bool? = nil) -> Binding<Int> {
        Binding(get: {
            let point = ((corner ?? second) ? editing.cornerB : editing.cornerA) ?? editing.cornerA ?? BlockPosition.zero
            return point[axis]
        },set: { editing.setCornerCoordinate($0,second: corner ?? second,axis: axis) })
    }
}
