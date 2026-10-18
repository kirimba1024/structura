import Editing
import PixelUI
import Voxel
import Meshing
import SwiftUI

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var includesBounds = true

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if includesBounds { bounds }
            else { affectedBlocks }
            analysisSection
        }
    }

    @ViewBuilder private var bounds: some View {
        if editing.selection != nil {
            HStack {
                Text("Bounds").font(Appearance.note)
                Spacer()
                if editing.structure != nil { Button("All") { editing.selectDocument() }.disabled(editing.busy).hoverHint("Select the whole structure") }
                Button("Clear") { editing.clear() }.disabled(editing.busy).hoverHint("Clear selection\nRemove the selection outline. The blocks and accepted edits stay unchanged.")
            }
            SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() })
            affectedBlocks
        }
    }

    private var affectedBlocks: some View {
            VStack(alignment: .leading,spacing: 4) {
                PixelPicker(title: "Affected blocks",selection: $editing[dynamicMember: \.selectionModel.shape],values: SelectionShape.allCases)
                if editing.selectionModel.shape.usesThickness {
                    Stepper("Layers: \(editing.selectionModel.thickness)",value: $editing[dynamicMember: \.selectionModel.thickness],in: 1...16).fixedSize()
                        .hoverHint(editing.selectionModel.shape == .interior ? "Outer layers left out of the inside" : "Layers counted from the selection’s edge")
                }
            }.disabled(editing.busy || editing.preview != nil)
                .hoverHint("Filters blocks inside the A/B bounds for edits and copying. Box uses every block; Floor, Shell and the other options use part of that box. The outer bounds stay rectangular.")
    }

    private var analysisSection: some View {
        VStack(alignment: .leading,spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(),spacing: 4),count: 6),spacing: 4) {
                IconActionButton("chart.bar",title: "Analyze selection",detail: "Count the selected materials and connected parts. This does not change any blocks.") { editing.analyzeSelection() }
                IconActionButton("square.3.layers.3d",title: "Keep largest part",detail: "Preview keeping only the largest connected block part in this region. Entities stay unchanged. Review the result before Apply.") { editing.proposePreparation(largest: true) }
                IconActionButton("line.3.horizontal.decrease",title: "Remove small parts",detail: "Preview removing connected parts smaller than 8 blocks. Diagonal neighbours connect. Apply accepts the cleanup; Undo restores it.") { editing.filterSmallParts() }
                IconActionButton("wand.and.stars",title: "Prepare placement",detail: "Preview a placement-ready copy: replace bedrock and include air at door approaches. Review before Apply.") { editing.proposePreparation(largest: false) }
                IconActionButton("doc.on.doc",title: "Copy placement-ready",detail: "Prepare this selection on the clipboard, replacing bedrock and including air at door approaches. The original stays unchanged. Paste previews it.") { editing.preparePlacementClipboard(trimOnly: false) }
                IconActionButton("crop",title: "Copy trimmed",detail: "Copy the selection without empty margins. The original stays unchanged. Paste places the trimmed copy.") { editing.preparePlacementClipboard(trimOnly: true) }
            }
            if !editing.materialModel.analysisSummary.isEmpty { Text(editing.materialModel.analysisSummary).fixedSize(horizontal: false,vertical: true) }
            Stepper("Shape radius: \(editing.materialModel.morphologyRadius)",value: $editing[dynamicMember: \.materialModel.morphologyRadius],in: 1...32)
            HStack {
                Button("Expand…") { editing.proposeMorphology(dilate: true) }
                    .hoverHint("Expand shape\nPreview growing the non-air shape by the chosen radius inside the selection. Six face neighbours connect. Apply accepts the result.")
                Button("Shrink…") { editing.proposeMorphology(dilate: false) }
                    .hoverHint("Shrink shape\nPreview eroding the non-air shape by the chosen radius inside the selection. Six face neighbours connect. Apply accepts the result.")
            }
            PanelNote("Shapes use six face neighbors inside the selection.")
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
    }

}
