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
                if editing.structure != nil { Button("All") { editing.selectDocument() }.disabled(editing.busy).help("Select the whole structure") }
                Button("Clear") { editing.clear() }.disabled(editing.busy)
            }
            SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() })
            affectedBlocks
        }
    }

    private var affectedBlocks: some View {
            HStack {
                PixelPicker(title: "Affected blocks",selection: $editing[dynamicMember: \.selectionModel.shape],values: SelectionShape.allCases)
                if editing.selectionModel.shape.usesThickness {
                    Stepper("Layers: \(editing.selectionModel.thickness)",value: $editing[dynamicMember: \.selectionModel.thickness],in: 1...16).fixedSize()
                        .help(editing.selectionModel.shape == .interior ? "Outer layers left out of the inside" : "Layers counted from the selection’s edge")
                }
            }.disabled(editing.busy || editing.preview != nil)
                .help("Filters blocks inside the A/B bounds for edits and copying. Box uses every block; Floor, Shell and the other options use part of that box. The outer bounds stay rectangular.")
    }

    private var analysisSection: some View {
        DisclosureGroup("Analyze and clean up…") {
            Button("Analyze selection") { editing.analyzeSelection() }
            Button("Largest part…") { editing.proposePreparation(largest: true) }
            Button("Remove small parts…") { editing.filterSmallParts() }.help("Remove parts smaller than 8 blocks; diagonal neighbors connect")
            Button("Prepare placement…") { editing.proposePreparation(largest: false) }
            Button("Copy placement-ready") { editing.preparePlacementClipboard(trimOnly: false) }
            Button("Copy trimmed") { editing.preparePlacementClipboard(trimOnly: true) }
            PanelNote("Placement preparation replaces bedrock with cobblestone and includes air at door approaches. Copy trimmed only removes empty outer margins. Review the clipboard with Paste before Apply.")
            if !editing.materialModel.analysisSummary.isEmpty { Text(editing.materialModel.analysisSummary).fixedSize(horizontal: false,vertical: true) }
            Stepper("Shape radius: \(editing.materialModel.morphologyRadius)",value: $editing[dynamicMember: \.materialModel.morphologyRadius],in: 1...32)
            HStack {
                Button("Expand…") { editing.proposeMorphology(dilate: true) }
                Button("Shrink…") { editing.proposeMorphology(dilate: false) }
            }
            PanelNote("Shapes use six face neighbors inside the selection.")
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
    }

}
