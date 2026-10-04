import SwiftUI

struct SelectionEditor: View {
    @ObservedObject var editing: EditingSession
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(alignment: .leading,spacing: 8) {
            bounds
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
            HStack {
                PixelPicker(title: "Shape",selection: $editing.shape,values: SelectionShape.allCases)
                if editing.shape.usesThickness {
                    Stepper("Layers: \(editing.thickness)",value: $editing.thickness,in: 1...16).fixedSize()
                        .help(editing.shape == .interior ? "Outer layers left out of the inside" : "Layers counted from the selection’s edge")
                }
            }.disabled(editing.busy || editing.preview != nil)
        }
    }

    private var analysisSection: some View {
        DisclosureGroup("Analyze and clean up…") {
            Button("Analyze selection") { editing.analyzeSelection() }
            Button("Largest part…") { editing.proposePreparation(largest: true) }
            Button("Remove small parts…") { editing.filterSmallParts() }.help("Remove parts smaller than 8 blocks; diagonal neighbors connect")
            Button("Prepare placement…") { editing.proposePreparation(largest: false) }
            Button("Copy placement-ready") { editing.preparePlacementClipboard(trimOnly: false) }
            Button("Copy trimmed") { editing.preparePlacementClipboard(trimOnly: true) }
            if !editing.analysisSummary.isEmpty { Text(editing.analysisSummary).fixedSize(horizontal: false,vertical: true) }
            Stepper("Shape radius: \(editing.morphologyRadius)",value: $editing.morphologyRadius,in: 1...32)
            HStack {
                Button("Expand…") { editing.proposeMorphology(dilate: true) }
                Button("Shrink…") { editing.proposeMorphology(dilate: false) }
            }
            PanelNote("Shapes use six face neighbors inside the selection.")
        }.disabled(editing.busy || editing.fileBusy || editing.preview != nil)
    }

}
