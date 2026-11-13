import DataUI
import Document
import Editing
import PixelUI
import SwiftUI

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
                                ? "Place blocks\nAdd blocks against the pointed face, building outward from the existing surface."
                                : "Replace blocks\nChange the blocks under the pointer without adding a layer in front of the surface."
                        )
                        Text("Size").font(Appearance.note)
                        PixelIntegerStepper(
                            "Brush size", value: $editing[dynamicMember: \.brushModel.brushWidth], range: 1...33, step: 2,
                            detail: "Width in blocks: 1, 3, 5…33. 1 changes one block; even widths round up to keep the brush centered."
                        ).frame(width: 96)
                        Text("blocks").font(Appearance.note)
                        IconActionButton(
                            "slider.horizontal.3", title: "Paint material and conditions",
                            detail: "Show or hide the mixture, block properties, build plane and destination conditions below the catalog.",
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
            if editing.materialModel.mixture.isEmpty {
                let identifier = editing.materialModel.blockIdentifier
                ResourceIcon(identifier, kind: "block", materials: editing.exportMaterials, side: Appearance.controlHeight)
                Text(ObjectNames.display(identifier.components(separatedBy: "[")[0])).font(Appearance.note).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).hoverHint("Paint material\n" + identifier)
            } else {
                ActionIcon("square.grid.3x3.fill").frame(width: Appearance.controlHeight, height: Appearance.controlHeight)
                Text("Material mixture").font(Appearance.note).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    .hoverHint("Paint material mixture\n" + editing.materialModel.mixture)
            }
            if !editing.materialModel.filterExpression.isEmpty {
                IconActionButton(
                    "xmark", title: "Clear Paint conditions",
                    detail: "Current condition: " + editing.materialModel.filterExpression + "\nClick to allow every destination block.", selected: true,
                    disabledReason: editing.busy || editing.preview != nil || editing.brushModel.strokeActive ? "Finish the current edit first" : nil
                ) { editing.materialModel.filterExpression = "" }
            }
        }.frame(height: Appearance.controlHeight)
    }

    private var paintSettings: some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            BlockMixturePanel(
                identifier: $editing[dynamicMember: \.materialModel.blockIdentifier], expression: $editing[dynamicMember: \.materialModel.mixture],
                seed: $editing[dynamicMember: \.materialModel.mixtureSeed], gradient: $editing[dynamicMember: \.materialModel.gradient],
                materials: editing.exportMaterials)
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
                height: editing.height.minimum...editing.height.maximum - 1, reference: editing.materialModel.blockIdentifier, title: "Paint destination blocks"
            )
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
        ResourceBrowserGeometry(showsNames: true).embeddedHeight(maximum: maximumHeight / 2, showsTypes: true, maximumRows: 3)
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
