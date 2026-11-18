import Assets
import DataUI
import Document
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionCompositionPanel: View {
    let value: SelectionComposition
    let materials: MaterialLibrary?
    var openResource: ((WikiSchema.Resource) -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 4)], spacing: 4) {
                count("Blocks", value.blocks)
                count("Air cells", value.air)
                if value.excluded > 0 { count("Excluded cells", value.excluded) }
                count("Entities", value.entities)
                count("Block data", value.blockData)
                ReferenceFactRow("DataVersion") { Text(String(value.dataVersion)) }
            }
            materialList
        }
    }

    private func count(_ title: String, _ count: Int) -> some View {
        ReferenceFactRow(title) { Text(count.formatted()).monospacedDigit() }
    }

    private var materialList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Materials · \(value.materials.count)").font(Appearance.body).hoverHint(
                "Selection materials\nCounts belong to this same selection and document revision.")
            LazyVStack(alignment: .leading, spacing: 8) {
                ForEach(value.materials) { part in
                    let fraction = Double(part.count) / Double(max(1, value.blocks))
                    HStack(spacing: 6) {
                        ResourceIcon(part.id, kind: "block", materials: materials)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Text(ObjectNames.display(part.id)).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(part.count.formatted()).monospacedDigit()
                            }
                            GeometryReader { proxy in
                                Rectangle().fill(Appearance.accent.opacity(0.12))
                                    .overlay(alignment: .leading) { Rectangle().fill(Appearance.accent).frame(width: proxy.size.width * fraction) }
                            }.frame(height: 3)
                        }
                        Text(fraction.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit().frame(width: 45, alignment: .trailing)
                        if let openResource {
                            IconActionButton("book", title: "Wiki: " + ObjectNames.display(part.id), detail: "Read the block article for " + part.id) {
                                openResource(.init(resourceID: part.id, kind: .block))
                            }
                        }
                    }.font(Appearance.note).hoverHint(part.id + " · \(part.count.formatted()) blocks")
                }
            }
        }
    }

}
