import SwiftUI

struct ProjectionPanel: View {
    static let width = Appearance.panelWidth
    static let height = Appearance.controlHeight*2+200+36+12+16
    @ObservedObject var projections: ProjectionSession
    let session: EditorSession
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            HStack(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(SelectionViewMode.allCases,id: \.self) { mode in
                        Button(mode == .sides ? "6 sides" : mode.rawValue) { projections.mode = mode }
                            .buttonStyle(PixelButtonStyle(expands: true,selected: projections.mode == mode))
                            .frame(width: mode == .sides ? 92 : 52)
                    }
                }.buttonStyle(PixelButtonStyle(expands: true)).frame(width: 152)
                ZStack { if projections.running { ProgressView().controlSize(.mini) } }.frame(width: 12)
                Spacer(minLength: 0)
                if projections.mode == .sides {
                    PixelPicker(title: "",selection: $projections.coloring,values: ProjectionColoring.allCases).frame(width: 108).disabled(projections.isEntity)
                }
            }.frame(height: Appearance.controlHeight)
            ZStack {
                if projections.mode == .model {
                    if projections.model != nil { SelectionModelView(session: session,projections: projections) }
                } else if let sheet = projections.sheet,sheet.views.count == projections.images.count {
                    views(sheet)
                }
            }.frame(width: Self.width-16,height: 200).clipped().border(Appearance.muted,width: 1)
            ZStack(alignment: .leading) { if projections.mode == .sides {
                HStack(spacing: 4) {
                    layer("Envelope",.envelope,color: Color(red: 190/255,green: 76/255,blue: 226/255))
                    layer("Aura",.aura,color: Color(red: 56/255,green: 192/255,blue: 224/255))
                    layer("Cavern",.cavern,color: Color(red: 88/255,green: 132/255,blue: 235/255))
                    layer("Ground",.ground,color: .black.opacity(0.45))
                }.disabled(projections.isEntity)
            } }.frame(height: Appearance.controlHeight)
            ScrollView { PanelNote([projections.status,projections.mode == .sides ? "Click a view to look from that side." : ""].filter { !$0.isEmpty }.joined(separator: "\n")) }
                .frame(height: 36)
        }.font(Appearance.body).padding(8).frame(width: Self.width,height: Self.height,alignment: .leading)
            .background(Appearance.paper)
    }

    private func views(_ sheet: ProjectionSheet) -> some View {
        let columns = [[0,3],[1,4],[2,5]],gap: CGFloat = 4,available = Self.width-16-gap*2
        let widths = columns.map { column in column.map { sheet.views[$0].geometry.width }.max()! }
        let heights = [[0,1,2],[3,4,5]].map { row in row.map { sheet.views[$0].geometry.height }.max()! }
        let columnWidth = available/3
        let fitted = min(columnWidth/CGFloat(widths.max()!),156/CGFloat(heights.reduce(0,+)))
        let pixels = Int(floor(fitted*displayScale)),scale = pixels >= 1 ? CGFloat(pixels)/displayScale : fitted
        let images = projections.images(pixelsPerBlock: max(1,pixels)),density = pixels >= 1 ? displayScale : 1
        return Grid(alignment: .topLeading,horizontalSpacing: gap,verticalSpacing: gap) {
            ForEach(0..<2,id: \.self) { row in
                GridRow {
                    ForEach(0..<3,id: \.self) { column in
                        let index = columns[column][row]
                        side(sheet.views[index],image: images[index],scale: scale,density: density)
                            .frame(width: columnWidth,height: CGFloat(heights[row])*scale+20,alignment: .top)
                    }
                }
            }
        }
    }

    private func side(_ view: ProjectionView,image: CGImage,scale: CGFloat,density: CGFloat) -> some View {
        VStack(alignment: .leading,spacing: 2) {
            Text(view.geometry.projection.rawValue).font(Appearance.note).lineLimit(1).fixedSize()
            Image(decorative: image,scale: density).resizable().interpolation(.none)
                .frame(width: CGFloat(view.geometry.width)*scale,height: CGFloat(view.geometry.height)*scale)
                .border(Appearance.muted,width: 1)
                .contentShape(Rectangle())
                .onTapGesture { location in
                    guard !projections.running else { return }
                    guard let block = view.block(x: Int(location.x/scale),y: Int(location.y/scale)) else { return }
                    session.look(at: block,from: view.geometry.projection)
                }
        }
    }

    private func layer(_ title: String,_ layer: ProjectionLayers,color: Color) -> some View {
        let selected = projections.layers.contains(layer)
        return Button {
            if selected { projections.layers.remove(layer) } else { projections.layers.insert(layer) }
        } label: {
            HStack(spacing: 3) {
                Rectangle().fill(color).frame(width: 8,height: 8)
                Text(title).font(Appearance.note).fixedSize()
            }
        }.buttonStyle(PixelButtonStyle(expands: true,selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
