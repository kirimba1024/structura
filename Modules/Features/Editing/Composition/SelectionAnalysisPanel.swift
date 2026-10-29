import Assets
import DataUI
import Document
import Editing
import PixelUI
import Voxel
import WorldModel
import SwiftUI

struct SelectionAnalysisPanel: View {
    let result: SelectionAnalysisSnapshot
    let materials: MaterialLibrary?
    private var summary: StructureSummary { result.analysis.structure }

    var body: some View {
        VStack(alignment: .leading,spacing: 12) {
            VStack(alignment: .leading,spacing: 4) {
                ActionLabel("Selection analysis",symbol: "chart.bar").lineLimit(1)
                let size = result.request.selection.dimensions
                Text("Bounds \(size.x) × \(size.y) × \(size.z) · \(result.request.selection.volume.formatted()) cells")
                    .font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            }
            LazyVGrid(columns: [GridItem(.flexible()),GridItem(.flexible())],spacing: 4) {
                metric("Blocks",summary.occupiedCells,symbol: "cube.fill")
                metric("Materials",result.materials.count,symbol: "square.grid.2x2")
                metric("Block groups",result.analysis.connectedComponents,symbol: "square.3.layers.3d")
                    .hoverHint("Block groups\nBlocks joined through their faces form one group. Edge and corner contact do not connect groups.")
                metric("Enclosed spaces",result.analysis.enclosedAirSpaces,symbol: "square.dashed")
            }
            HStack(spacing: 12) {
                ActionLabel("\(summary.floorCount) "+(summary.floorCount == 1 ? "floor" : "floors"),symbol: "square.3.layers.3d")
                ActionLabel("\(summary.doorCount) "+(summary.doorCount == 1 ? "door" : "doors"),symbol: "door.left.hand.closed")
                ActionLabel("\(result.analysis.entityRoots) "+(result.analysis.entityRoots == 1 ? "entity" : "entities"),symbol: "pawprint")
            }.font(Appearance.note).foregroundStyle(Appearance.secondaryInk)
            materialList
            if !summary.findings.isEmpty {
                VStack(alignment: .leading,spacing: 6) {
                    ActionLabel("Review selection · \(summary.findings.count)",symbol: "exclamationmark.triangle")
                        .foregroundStyle(AnglePresentation.pitch)
                    ForEach(summary.findings.indices,id: \.self) { index in finding(summary.findings[index]) }
                }
            }
            VStack(alignment: .leading,spacing: 4) {
                detail("Footprint angle",value: summary.orientation.formatted(.number.precision(.fractionLength(1)))+"°",hint: "Estimated horizontal axis of the occupied footprint; this does not rotate the selection.")
                detail("Light proximity",value: summary.lightCoverage.formatted(.percent.precision(.fractionLength(0))),hint: "Share of air near known active light sources. This estimate ignores walls and Minecraft light propagation.")
                if !summary.families.entries.isEmpty {
                    Text(summary.families.entries.map { ObjectNames.display($0.name)+" "+($0.percent/100).formatted(.percent.precision(.fractionLength(0))) }.joined(separator: " · "))
                        .foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false,vertical: true)
                }
                if !result.analysis.placement.enclosedOmittedVolumes.isEmpty || !result.analysis.placement.omittedDoorApproaches.isEmpty {
                    Text("\(result.analysis.placement.enclosedOmittedVolumes.count) omitted pockets · \(result.analysis.placement.omittedDoorApproaches.count) missing door approaches")
                }
            }.font(Appearance.note)
        }.padding(8).background(Appearance.input).border(Appearance.muted).frame(maxWidth: .infinity,alignment: .leading)
    }

    private func metric(_ title: String,_ value: Int,symbol: String) -> some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(value.formatted()).font(.system(size: 23,weight: .semibold,design: .rounded)).foregroundStyle(Appearance.accent)
            ActionLabel(title,symbol: symbol).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
        }.frame(maxWidth: .infinity,alignment: .leading).padding(8).background(Appearance.paper)
    }

    private var materialList: some View {
        VStack(alignment: .leading,spacing: 6) {
            Text("Materials").font(Appearance.body)
            ScrollView {
                LazyVStack(alignment: .leading,spacing: 8) {
                    ForEach(result.materials) { part in
                        let fraction = Double(part.count)/Double(max(1,summary.occupiedCells))
                        HStack(spacing: 6) {
                            ResourceIcon(part.id,kind: "block",materials: materials)
                            VStack(alignment: .leading,spacing: 3) {
                                HStack(spacing: 4) {
                                    Text(ObjectNames.display(part.id)).lineLimit(1)
                                    Spacer(minLength: 4)
                                    Text(part.count.formatted()).monospacedDigit()
                                }
                                GeometryReader { proxy in
                                    Rectangle().fill(Appearance.accent.opacity(0.12))
                                        .overlay(alignment: .leading) { Rectangle().fill(Appearance.accent).frame(width: proxy.size.width*fraction) }
                                }.frame(height: 3)
                            }
                            Text(fraction.formatted(.percent.precision(.fractionLength(1)))).monospacedDigit().frame(width: 45,alignment: .trailing)
                        }.font(Appearance.note).hoverHint(ObjectNames.display(part.id)+"\n"+part.id+" · \(part.count.formatted()) blocks")
                    }
                }
            }.frame(height: min(210,CGFloat(result.materials.count)*34))
        }
    }

    private func detail(_ title: String,value: String,hint: String) -> some View {
        HStack { Text(title).foregroundStyle(Appearance.secondaryInk); Spacer(); Text(value).monospacedDigit() }.hoverHint(title+"\n"+hint)
    }

    private func finding(_ value: StructureFinding) -> some View {
        let title: String,detail: String,amount: String
        switch value {
        case .disconnected(let parts,let fraction):
            title = "Disconnected parts"; amount = "\(parts)"
            detail = fraction.formatted(.percent.precision(.fractionLength(1)))+" of blocks lie outside the largest part. Keep them if intentional."
        case .floating(let fraction):
            title = "Unsupported blocks"; amount = fraction.formatted(.percent.precision(.fractionLength(1)))
            detail = "No support path to the bottom of this selection. This can be intentional."
        case .sparse(let density):
            title = "Empty margins"; amount = density.formatted(.percent.precision(.fractionLength(1)))+" filled"
            detail = "Most of the bounds are empty. Copy trimmed can remove unused margins."
        case .terrain(let fraction):
            title = "Ground material"; amount = fraction.formatted(.percent.precision(.fractionLength(1)))
            detail = "Check whether the surrounding terrain belongs to your selection."
        case .bedrock(let fraction):
            title = "Bedrock"; amount = fraction.formatted(.percent.precision(.fractionLength(1)))
            detail = "Review this material before placing the selection elsewhere."
        }
        return VStack(alignment: .leading,spacing: 3) {
            HStack { Text(title).fontWeight(.medium); Spacer(); Text(amount).monospacedDigit() }
            Text(detail).foregroundStyle(Appearance.secondaryInk).fixedSize(horizontal: false,vertical: true)
        }.font(Appearance.note).padding(8).frame(maxWidth: .infinity,alignment: .leading)
            .background(AnglePresentation.pitch.opacity(0.07))
            .overlay(alignment: .leading) { Rectangle().fill(AnglePresentation.pitch).frame(width: 2) }
    }
}
