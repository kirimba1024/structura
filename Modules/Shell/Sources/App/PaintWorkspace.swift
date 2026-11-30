import DataUI
import Document
import Editing
import PixelUI
import SwiftUI
import Voxel

struct PaintWorkspace: View {
    let session: DocumentSession
    @Bindable var editing: EditingSession
    let height: CGFloat
    @Environment(\.pixelOverlayControls) private var overlayControls

    private var freshPlacement: Bool { editing.preview?.placement.map { $0.source == nil } == true }

    var body: some View {
        PaintWorkspaceLayout(maximumHeight: height) {
            ScenePalette(session: session, embedded: true).frame(maxWidth: .infinity, maxHeight: .infinity)
                .workspaceToolFrame(overlayControls ? "overlay.context.catalog" : nil).environment(\.workspaceToolFrameScope, nil)
            VStack(alignment: .leading, spacing: Appearance.grid) {
                if freshPlacement || editing.isStamping {
                    PlacementSettings(editing: editing, session: session)
                        .padding(.horizontal, Appearance.panelPadding)
                        .environment(\.workspaceToolFrameScope, overlayControls ? "overlay.context.scroll." : nil)
                } else if session.paletteTab == .blocks {
                    paintMaterial
                        .padding(.horizontal, Appearance.panelPadding)
                        .workspaceToolFrame(overlayControls ? "overlay.context.commands" : nil)
                    HStack(spacing: 4) {
                        PixelPicker(
                            title: "Paint operation", selection: $editing[dynamicMember: \.brushModel.placeBlocks], values: [true, false],
                            label: { $0 ? "Place" : "Replace" }
                        ).fixedSize().hoverHint(
                            editing.brushModel.placeBlocks
                                ? "Place blocks\nAdd blocks against the pointed face. The selected orientation stays fixed; attached blocks follow their support."
                                : "Replace blocks\nChange the blocks under the pointer without adding a layer in front of the surface."
                        )
                        Text("Size").font(Appearance.note)
                        PixelIntegerStepper(
                            "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: BrushSettings.widthRange,
                            detail: "Width in blocks: 1…33. Each arrow changes it by one; even sizes are kept exactly. Brush height is separate."
                        ).frame(width: 96)
                        Text("blocks").font(Appearance.note)
                        IconActionButton(
                            "slider.horizontal.3", title: "Paint material and conditions",
                            detail: "Show or hide block properties, the build plane and destination conditions below the catalog.",
                            selected: session.inspectorBrushSettingsShown
                        ) {
                            session.inspectorBrushSettingsShown.toggle()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).frame(height: Appearance.controlHeight).padding(.horizontal, Appearance.panelPadding)
                        .disabled(editing.busy || editing.preview != nil || editing.brushModel.strokeActive)
                    PointerTools(editing: editing, session: session).brushGeometry.padding(.horizontal, Appearance.panelPadding)
                } else {
                    Text(session.paletteTab.prompt).font(Appearance.note)
                        .frame(height: Appearance.controlHeight).padding(.horizontal, Appearance.panelPadding)
                }
                if session.inspectorBrushSettingsShown, session.paletteTab == .blocks, !freshPlacement, !editing.isStamping {
                    Rectangle().fill(Appearance.muted).frame(height: 1)
                    ContentSizedScrollView(maximumHeight: min(240, max(Appearance.controlHeight * 2, height * 0.4))) {
                        paintSettings.padding(Appearance.panelPadding)
                    }
                }
            }.padding(.bottom, Appearance.panelPadding)
        }
    }

    private var paintMaterial: some View {
        HStack(spacing: Appearance.grid) {
            let identifier = editing.materialModel.blockIdentifier
            let expression = editing.materialModel.filterExpression
            ResourceIcon(identifier, kind: "block", materials: editing.exportMaterials, side: Appearance.controlHeight)
            Text(ObjectNames.display(identifier.components(separatedBy: "[")[0])).font(Appearance.note).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).hoverHint("Paint material\n" + identifier)
            if !expression.isEmpty {
                let summary = conditionSummary(expression)
                Text(summary).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
                    .hoverHint("Paint destination condition\n" + summary)
                IconActionButton(
                    "xmark", title: "Clear Paint conditions",
                    detail: "Current condition: " + expression + "\nClick to allow every destination block.", selected: true,
                    disabledReason: editing.busy || editing.preview != nil || editing.brushModel.strokeActive ? "Finish the current edit first" : nil
                ) { editing.materialModel.filterExpression = "" }
            }
        }.frame(height: Appearance.controlHeight)
    }

    private func conditionSummary(_ expression: String) -> String {
        guard expression.utf8.prefix(257).count <= 256 else { return "Conditions active" }
        return switch try? BlockExpression.predicate(expression) {
        case .name(let name): "Only " + ObjectNames.display(name)
        case .air: "Air only"
        case .solid: "Non-air only"
        case .some(.any): "Any block"
        case nil: "Check conditions"
        default: "Conditions active"
        }
    }

    private var paintSettings: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            HStack(spacing: Appearance.grid) {
                Text("Build plane Y").font(Appearance.note)
                PixelIntegerField(
                    "Build plane Y",
                    value: Binding(get: { editing.buildPlaneY ?? editing.editingBounds?.lower.y ?? 0 }, set: { editing.brushModel.planeY = $0 }),
                    range: editing.height.minimum...editing.height.maximum - 1, detail: "Placement height in empty space. This guide is not saved as blocks."
                ).frame(width: 64)
            }
            BlockConditionsPanel(
                expression: $editing[dynamicMember: \.materialModel.filterExpression], materials: editing.exportMaterials,
                reference: editing.materialModel.blockIdentifier, title: "Paint destination blocks"
            )
            BlockStateFields(identifier: $editing[dynamicMember: \.materialModel.blockIdentifier], materials: editing.exportMaterials)
        }.disabled(
            reason: editing.busy || editing.fileBusy
                ? "Wait for the current operation to finish"
                : editing.preview != nil
                    ? "Apply or cancel the current preview first" : editing.brushModel.strokeActive ? "Finish or cancel the brush stroke first" : nil)
    }

}

private struct PaintWorkspaceLayout: Layout {
    let maximumHeight: CGFloat
    private var catalogHeight: CGFloat {
        let geometry = ResourceBrowserGeometry(showsNames: true)
        let parameters = Appearance.controlHeight * 4 + Appearance.grid * 3 + Appearance.panelPadding
        let available = max(0, maximumHeight - parameters - Appearance.grid)
        let twoRows = geometry.embeddedHeight(maximum: available, showsTypes: true, maximumRows: 2)
        return geometry.embeddedHeight(maximum: min(available, max(maximumHeight / 2, twoRows)), showsTypes: true, maximumRows: 3)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Appearance.panelWidth
        let available = max(0, maximumHeight - catalogHeight - Appearance.grid)
        let parameters = subviews[1].sizeThatFits(.init(width: width, height: available))
        return CGSize(width: width, height: catalogHeight + Appearance.grid + min(available, parameters.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: catalogHeight))
        subviews[1].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + catalogHeight + Appearance.grid), anchor: .topLeading,
            proposal: .init(width: bounds.width, height: max(0, bounds.height - catalogHeight - Appearance.grid)))
    }
}
