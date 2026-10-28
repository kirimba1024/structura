import Editing
import PixelUI
import Voxel
import Meshing
import SwiftUI

struct SelectionEditor: View {
    @Bindable var editing: EditingSession
    @Bindable var session: DocumentSession
    var includesBounds = true
    var includesAnalysis = true
    var showsBoundsCoordinates = true

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            if includesBounds { bounds }
            else { affectedBlocks }
            analysisSection
            if includesAnalysis { analysisResults }
        }
    }

    @ViewBuilder private var bounds: some View {
        if editing.selection != nil {
            HStack {
                Text("Selection bounds").font(Appearance.note)
                Spacer()
                if editing.structure != nil { IconActionButton("square.dashed",title:"Select whole structure",detail:"Select the entire structure. This changes only the selection.") { editing.selectDocument() }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : nil) }
                IconActionButton("xmark",title:"Clear selection",detail:"Remove the selection outline. The blocks and accepted edits stay unchanged.") { editing.clear() }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : nil)
            }
            Text("Resize the selected area; contents stay in place.").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                .fixedSize(horizontal: false,vertical: true)
            SelectionBoundsPanel(editing: editing,pick: { session.startSelecting() },showsCoordinates: showsBoundsCoordinates)
            affectedBlocks
        }
    }

    private var affectedBlocks: some View {
            HStack(spacing: 4) {
                PixelPicker(title: "Affected blocks",selection: $editing[dynamicMember: \.selectionModel.shape],values: SelectionShape.allCases)
                if editing.selectionModel.shape.usesThickness {
                    PixelIntegerField("Selection layers",value: $editing[dynamicMember: \.selectionModel.thickness],range: 1...16,detail: editing.selectionModel.shape == .interior ? "Outer layers left out of the inside." : "Layers counted from the selection’s edge.").frame(width: 56)
                }
            }.disabled(reason: editing.busy ? "Wait for the current edit to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
                .hoverHint("Filters blocks inside the A/B bounds for edits and copying. Box uses every block; Floor, Shell and the other options use part of that box. The outer bounds stay rectangular.")
    }

    private var analysisSection: some View {
        VStack(alignment: .leading,spacing: 8) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(Appearance.controlHeight),spacing: 4),count: 6),alignment: .leading,spacing: 4) {
                IconActionButton("chart.bar",title: "Analyze selection",detail: "Count the selected materials and connected parts. This does not change any blocks.") { editing.analyzeSelection() }
                IconActionButton("square.3.layers.3d",title: "Keep largest part",detail: "Preview keeping only the largest connected block part in this region. Entities stay unchanged. Review the result before Apply.") { editing.proposePreparation(largest: true) }
                IconActionButton("line.3.horizontal.decrease",title: "Remove small parts",detail: "Preview removing connected parts smaller than 8 blocks. Diagonal neighbours connect. Apply accepts the cleanup; Undo restores it.") { editing.filterSmallParts() }
                IconActionButton("wand.and.stars",title: "Clean up selected blocks",detail: "Before reusing a build: replace bedrock with cobblestone, reconnect glass panes and iron bars, and add air in skipped enclosed spaces and door approaches so a later paste clears those spaces. Review the preview; Apply changes this selection and Undo restores it.") { editing.proposePreparation(largest: false) }
                IconActionButton("doc.on.doc",title: "Copy with block cleanup",detail: "Copy and trim this build, replace bedrock with cobblestone, reconnect panes and bars, and keep air inside and at doorways. Skip exterior air so Paste preserves the surrounding terrain. The source stays unchanged.") { editing.preparePlacementClipboard(trimOnly: false) }
                IconActionButton("crop",title: "Copy trimmed",detail: "Copy the selection without empty margins. The original stays unchanged. Paste places the trimmed copy.") { editing.preparePlacementClipboard(trimOnly: true) }
            }
            HStack(spacing: 4) {
                Text("Shape radius").font(Appearance.note)
                PixelIntegerField("Shape radius",value: $editing[dynamicMember: \.materialModel.morphologyRadius],range: 1...32,detail: "Distance in blocks used by Expand and Shrink.").frame(width: 40)
                Text("blocks").font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
                IconActionButton("arrow.up.left.and.arrow.down.right",title:"Expand…",detail:"Preview growing the non-air shape by the chosen radius inside the selection. Six face neighbours connect. Apply accepts the result.") { editing.proposeMorphology(dilate: true) }
                IconActionButton("arrow.down.right.and.arrow.up.left",title:"Shrink…",detail:"Preview shrinking the non-air shape by the chosen radius. Apply accepts the result; Undo restores the contents.") { editing.proposeMorphology(dilate: false) }
            }
        }.disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current edit or file operation to finish" : editing.preview != nil ? "Apply or cancel the current preview first" : nil)
    }

    @ViewBuilder var analysisResults: some View {
        if let result = editing.currentAnalysis { SelectionAnalysisPanel(result: result,materials: editing.exportMaterials) }
    }

}
