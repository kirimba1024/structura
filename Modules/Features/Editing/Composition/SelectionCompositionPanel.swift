import Analysis
import Assets
import DataUI
import Document
import PixelUI
import SwiftUI

struct SelectionCompositionPanel: View {
    @Bindable var projections: ProjectionSession
    let materials: MaterialLibrary?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let value = projections.composition {
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 4) {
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
                                ResourceIcon(part.id, kind: "block", materials: materials)
                                Text(ObjectNames.display(part.id)).lineLimit(1).hoverHint(part.id + " · \(part.count.formatted()) blocks")
                                Spacer(minLength: 4)
                                Text(part.count.formatted()).monospacedDigit()
                                if let entry = materials?.guide?.entry(part.id), let wiki = entry.wiki {
                                    Link(destination: wiki) { ActionIcon("book") }.hoverHint("Read about " + entry.name).accessibilityLabel(
                                        "Wiki: " + entry.name)
                                }
                            }
                        }
                    }
                }.hoverHint("Selection materials\nDataVersion \(value.dataVersion). Every material is listed; scroll for more.")
            } else {
                Text(projections.running ? "Reading selection…" : "Select an area to inspect its contents")
            }
        }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
    }
}
