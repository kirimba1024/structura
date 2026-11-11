import Assets
import DataUI
import Editing
import Meshing
import Minecraft
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct PlacementSettings: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    @State private var optionsShown = false

    init(editing: EditingSession) {
        self.editing = editing
        placing = editing.placement
    }

    var body: some View {
        HStack(spacing: Appearance.grid) {
            PaintContentThumbnail(editing: editing)
            Text(editing.placementName).font(Appearance.note).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hoverHint(editing.placementName + "\n" + placementHint)
            if let clipboard = editing.paintClipboard ?? editing.preview?.placement?.clipboard, !clipboard.isEntityOnly {
                IconActionButton(
                    "slider.horizontal.3", title: "Copy placement options",
                    detail: "Adjust this block copy's orientation, spacing and destination filter. Opening these options does not place a copy.",
                    disabledReason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil
                ) { optionsShown = true }
                .hintPopover(isPresented: $optionsShown) { copyOptions(clipboard) }
            }
        }.frame(height: Appearance.controlHeight)
            .accessibilityElement(children: .contain).accessibilityLabel("Paint content: " + editing.placementName).accessibilityHint(placementHint)
    }

    private func copyOptions(_ clipboard: BlockClipboard) -> some View {
        VStack(alignment: .leading, spacing: Appearance.grid) {
            transforms
            if clipboard.entities?.isEmpty == false {
                PixelActionGroup {
                    PixelIconToggle(
                        "cube", title: "Place blocks", detail: "Include blocks and their saved data in this copy.",
                        isOn: Binding(get: { editing.preview?.placement?.blocks ?? placing.blocks }, set: { editing.setPlacement(blocks: $0) })
                    ).disabled(reason: placing.creatures ? nil : "Keep blocks or entities enabled")
                    PixelIconToggle(
                        "pawprint", title: "Place entities", detail: "Include creatures, vehicles, dropped items and passengers from this copy.",
                        isOn: Binding(get: { editing.preview?.placement?.creatures ?? placing.creatures }, set: { editing.setPlacement(creatures: $0) })
                    ).disabled(reason: placing.blocks ? nil : "Keep blocks or entities enabled")
                }
            }
            if editing.isStamping {
                HStack(spacing: Appearance.grid) {
                    Text("Spacing")
                    PixelIntegerField(
                        "Copy spacing", value: $placing.spacing, range: 1...512,
                        detail: "Distance in blocks between copies while dragging. Each click still places one copy."
                    ).frame(width: 64)
                    Text("blocks").font(Appearance.note)
                }.padding(.horizontal, Appearance.panelPadding)
            }
            PasteOptionsEditor(editing: editing) { optionsShown = false }
        }.padding(.top, Appearance.panelPadding).frame(width: Appearance.panelWidth)
            .disabled(editing.busy || editing.fileBusy)
    }

    private var placementHint: String {
        let immediate = editing.brushModel.applyImmediately
        if editing.preview?.isPlacement == true {
            if placing.followsCursor { return immediate ? "Click to place" : "Click to pin the position" }
            return immediate ? "Adjust, then place" : "Pinned · Adjust, then Apply"
        }
        return immediate ? "Click or drag to place copies" : "Click to pin a copy"
    }

    var transforms: some View {
        let unavailable = editing.preview?.isPlacement == true && !editing.isStamping && !editing.rotationAxes.contains(editing.transformAxis)
        return HStack(spacing: 4) {
            PixelPicker(title: "", selection: $editing.transformAxis, values: BlockAxis.allCases)
                .hoverHint("Rotation axis\nChoose the axis for a quarter turn.")
            IconActionButton(
                "rotate.right", title: "Rotate copy 90°", detail: "Turn the clipboard copy around the chosen axis.",
                disabledReason: unavailable ? "This copy cannot rotate around this axis" : nil
            ) { editing.transform(mirror: false) }
            PixelPicker(title: "", selection: $editing.mirrorAxis, values: BlockAxis.allCases)
                .hoverHint("Mirror axis\nChoose the axis to reflect the clipboard copy.")
            IconActionButton("arrow.left.and.right", title: "Mirror copy", detail: "Reflect the clipboard copy around the chosen axis.") {
                editing.transform(mirror: true)
            }
        }.fixedSize(horizontal: true, vertical: false).buttonStyle(PixelButtonStyle(expands: true)).disabled(editing.busy || editing.fileBusy)
    }

}

extension Formatter {
    @MainActor static let blockCoordinate: NumberFormatter = {
        let value = NumberFormatter()
        value.numberStyle = .decimal
        value.usesGroupingSeparator = false
        value.minimum = NSNumber(value: WorldLimits.horizontal.lowerBound)
        value.maximum = NSNumber(value: WorldLimits.horizontal.upperBound)
        return value
    }()
}

private struct PaintContentThumbnail: View {
    let editing: EditingSession
    @State private var image: CGImage?
    @State private var problem: String?

    private var request: String { editing.placement.contentID.uuidString + (editing.exportMaterials?.fingerprint.base64EncodedString() ?? "") }

    var body: some View {
        CatalogThumbnail(image: image, name: editing.placementName)
            .overlay(alignment: .bottomTrailing) {
                if let problem {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        .font(.system(size: 12)).hoverHint("Preview failed\n" + problem)
                }
            }
            .onChange(of: problem) { _, problem in
                if let problem { editing.fail(WorldError.invalid("Unable to preview " + editing.placementName + ": " + problem)) }
            }
            .frame(width: Appearance.controlHeight, height: Appearance.controlHeight).accessibilityHidden(true)
            .task(id: request) {
                image = nil
                problem = nil
                guard let value = editing.paintClipboard ?? editing.preview?.placement?.clipboard,
                    value.indices.count <= 65_536, value.objects.count <= 256, (value.entities?.count ?? 0) <= 64,
                    let materials = editing.exportMaterials
                else { return }
                do {
                    let raster = try await editing.previewPool.runCancellable { check in
                        let mesh = try SurfaceMesh.build(value, materials: materials, maximumFaces: 8192, check: check)
                        try check()
                        return try OrthographicRaster.thumbnail(mesh, materials: materials, side: 40)
                    }
                    try Task.checkCancellation()
                    image = PixelImage.rgba(Data(raster.pixels), width: raster.width, height: raster.height)
                } catch is CancellationError {} catch {
                    problem = error.localizedDescription
                }
            }
    }
}
