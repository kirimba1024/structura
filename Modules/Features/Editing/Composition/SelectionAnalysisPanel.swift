import Assets
import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct SelectionAnalysisPanel: View {
    let result: SelectionAnalysisSnapshot
    let materials: MaterialLibrary?
    var openResource: ((WikiSchema.Resource) -> Void)? = nil
    private var summary: StructureSummary { result.analysis.structure }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SelectionCompositionPanel(value: result.composition, materials: materials, openResource: openResource)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 128), spacing: 4)], spacing: 4) {
                metric("Block groups", result.analysis.connectedComponents, symbol: "square.3.layers.3d")
                    .hoverHint("Block groups\nBlocks joined through their faces form one group. Edge and corner contact do not connect groups.")
                metric("Enclosed spaces", result.analysis.enclosedAirSpaces, symbol: "square.dashed")
            }
            if summary.occupiedCells > 0 {
                HStack(spacing: 12) {
                    ActionLabel("\(summary.floorCount) " + (summary.floorCount == 1 ? "floor" : "floors"), symbol: "square.3.layers.3d")
                    ActionLabel("\(summary.doorCount) " + (summary.doorCount == 1 ? "door" : "doors"), symbol: "door.left.hand.closed")
                }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            }
            if !summary.findings.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ActionLabel("Review selection · \(summary.findings.count)", symbol: "exclamationmark.triangle")
                        .foregroundStyle(AnglePresentation.pitch)
                    ForEach(summary.findings.indices, id: \.self) { index in finding(summary.findings[index]) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                detail(
                    "Footprint angle", value: summary.orientation.formatted(.number.precision(.fractionLength(1))) + "°",
                    hint: "Estimated horizontal axis of the occupied footprint; this does not rotate the selection.")
                detail(
                    "Light proximity", value: summary.lightCoverage.formatted(.percent.precision(.fractionLength(0))),
                    hint: "Share of air near known active light sources. This estimate ignores walls and Minecraft light propagation.")
                if !summary.families.entries.isEmpty {
                    Text(
                        summary.families.entries.map {
                            ObjectNames.display($0.name) + " " + ($0.percent / 100).formatted(.percent.precision(.fractionLength(0)))
                        }.joined(separator: " · ")
                    )
                    .foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
                }
                if !result.analysis.placement.enclosedOmittedVolumes.isEmpty || !result.analysis.placement.omittedDoorApproaches.isEmpty {
                    Text(
                        "\(result.analysis.placement.enclosedOmittedVolumes.count) omitted pockets · \(result.analysis.placement.omittedDoorApproaches.count) missing door approaches"
                    )
                }
            }.font(Appearance.note)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, _ value: Int, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value.formatted()).font(.system(size: 23, weight: .semibold, design: .rounded)).foregroundStyle(Appearance.accent)
            ActionLabel(title, symbol: symbol).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(8).background(Appearance.paper)
    }

    private func detail(_ title: String, value: String, hint: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Appearance.secondaryInk)
            Spacer()
            Text(value).monospacedDigit()
        }.hoverHint(title + "\n" + hint)
    }

    private func finding(_ value: StructureFinding) -> some View {
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(value.title).fontWeight(.medium)
                Spacer()
                Text(value.amount).monospacedDigit()
            }
            Text(value.detail).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false, vertical: true)
        }.font(Appearance.note).padding(8).frame(maxWidth: .infinity, alignment: .leading)
            .background(AnglePresentation.pitch.opacity(0.07))
            .overlay(alignment: .leading) { Rectangle().fill(AnglePresentation.pitch).frame(width: 2) }
    }
}
