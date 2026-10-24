import Analysis
import Assets
import DataUI
import Document
import Editing
import PixelUI
import SwiftUI

struct SelectionCompositionPanel: View {
    @ObservedObject var projections: ProjectionSession
    let materials: MaterialLibrary?
    var body: some View {
        VStack(alignment: .leading,spacing: 6) {
            if let value = projections.composition {
                LazyVGrid(columns: [GridItem(.flexible(),alignment: .leading),GridItem(.flexible(),alignment: .leading)],alignment: .leading,spacing: 4) {
                    Text("\(value.blocks.formatted()) blocks")
                    Text("\(value.entities.formatted()) entities")
                    Text("\(value.materials.count.formatted()) materials")
                    Text("\(value.blockData.formatted()) blocks with data")
                }.monospacedDigit()
                Text("\(value.air.formatted()) air cells")
                if value.excluded > 0 { Text("\(value.excluded.formatted()) cells excluded by shape") }
                ContentSizedScrollView(maximumHeight: 224) {
                    VStack(spacing: 4) {
                        ForEach(value.materials) { part in
                            HStack(spacing: 4) {
                                ResourceIcon(part.id,kind: "block",materials: materials)
                                Text(ObjectNames.display(part.id)).lineLimit(1).hoverHint(part.id+" · \(part.count.formatted()) blocks")
                                Spacer(minLength: 4)
                                Text(part.count.formatted()).monospacedDigit()
                                if let entry = materials?.guide?.entry(part.id),let wiki = entry.wiki {
                                    Link(destination: wiki) { Image(systemName: "book") }.hoverHint("Read about "+entry.name).accessibilityLabel("Wiki: "+entry.name)
                                }
                            }
                        }
                    }
                }.hoverHint("Selection materials\nDataVersion \(value.dataVersion). Every material is listed; scroll for more.")
            } else { Text(projections.running ? "Reading selection…" : "Select an area to inspect its contents") }
        }.font(Appearance.note).frame(maxWidth: .infinity,alignment: .leading)
    }
}

struct SelectionCompositionButton: View {
    let editing: EditingSession
    @State private var shown = false
    var body: some View {
        IconActionButton("info.circle",title: "About this selection",detail: "Show the selection's contents, counts and data version. Viewing this summary does not change the selected objects.") { shown.toggle() }
            .hintPopover(isPresented: $shown) {
                ContentSizedScrollView(maximumHeight: 360) { VStack(alignment: .leading,spacing: 8) {
                    Text(editing.selectionSummary).font(Appearance.body)
                    SelectionCompositionPanel(projections: editing.projections,materials: editing.exportMaterials)
                }.padding(12) }.frame(width: 320).background(Appearance.paper)
            }
    }
}
