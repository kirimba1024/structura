import SwiftUI

struct ProjectionPanel: View {
    static let width: CGFloat = 320
    @ObservedObject var projections: ProjectionSession
    let session: EditorSession

    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            HStack {
                Text("Six sides")
                if projections.running { ProgressView().controlSize(.mini) }
                Spacer()
                Picker("Colors",selection: $projections.coloring) {
                    ForEach(ProjectionColoring.allCases,id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 96)
                Button("×") { projections.shown = false }.help("Hide; View shows it again")
            }
            if let sheet = projections.sheet,sheet.views.count == projections.images.count { views(sheet) }
            HStack(spacing: 8) {
                layer("Envelope",.envelope,color: Color(red: 190/255,green: 76/255,blue: 226/255))
                layer("Aura",.aura,color: Color(red: 56/255,green: 192/255,blue: 224/255))
                layer("Cavern",.cavern,color: Color(red: 88/255,green: 132/255,blue: 235/255))
                layer("Ground",.ground,color: .black.opacity(0.45))
            }
            if !projections.status.isEmpty { PanelNote(projections.status) }
            if projections.sheet != nil { PanelNote("Click a view to look at that block from that side.") }
        }.font(Appearance.body).padding(8).frame(width: Self.width,alignment: .leading)
            .background(Appearance.paper.opacity(0.95))
    }

    private func views(_ sheet: ProjectionSheet) -> some View {
        let columns = [[0,3],[1,4],[2,5]],gap: CGFloat = 4,available = Self.width-16-gap*2
        let widths = columns.map { column in column.map { sheet.views[$0].geometry.width }.max()! }
        let heights = [[0,1,2],[3,4,5]].map { row in row.map { sheet.views[$0].geometry.height }.max()! }
        let scale = min(available/CGFloat(widths.reduce(0,+)),240/CGFloat(heights.reduce(0,+)))
        return Grid(alignment: .topLeading,horizontalSpacing: gap,verticalSpacing: gap) {
            ForEach(0..<2,id: \.self) { row in
                GridRow {
                    ForEach(0..<3,id: \.self) { column in
                        let index = columns[column][row]
                        side(sheet.views[index],image: projections.images[index],scale: scale)
                            .frame(width: CGFloat(widths[column])*scale,alignment: .topLeading)
                    }
                }
            }
        }
    }

    private func side(_ view: ProjectionView,image: CGImage,scale: CGFloat) -> some View {
        VStack(alignment: .leading,spacing: 2) {
            Text(view.geometry.projection.rawValue).font(Appearance.note)
            Image(decorative: image,scale: 1).resizable().interpolation(.none)
                .frame(width: CGFloat(view.geometry.width)*scale,height: CGFloat(view.geometry.height)*scale)
                .border(Appearance.muted,width: 1)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard let block = view.block(x: Int(location.x/scale),y: Int(location.y/scale)) else { return }
                    session.look(at: block,from: view.geometry.projection)
                }
        }
    }

    private func layer(_ title: String,_ layer: ProjectionLayers,color: Color) -> some View {
        Toggle(isOn: Binding(get: { projections.layers.contains(layer) },set: { if $0 { projections.layers.insert(layer) } else { projections.layers.remove(layer) } })) {
            HStack(spacing: 3) {
                Rectangle().fill(color).frame(width: 8,height: 8)
                Text(title).font(Appearance.note)
            }
        }
    }
}
