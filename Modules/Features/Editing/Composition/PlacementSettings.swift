import Assets
import DataUI
import Editing
import Meshing
import PixelUI
import SwiftUI
import Voxel
import WorldModel

struct PlacementSettings: View {
    @Bindable var editing: EditingSession
    @Bindable var placing: PlacementSession
    var session: DocumentSession?

    init(editing: EditingSession, session: DocumentSession? = nil) {
        self.editing = editing
        placing = editing.placement
        self.session = session
    }

    var body: some View {
        HStack(spacing: Appearance.grid) {
            PaintContentThumbnail(editing: editing)
            Text(editing.placementName).font(Appearance.note).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .hoverHint(editing.placementName + "\n" + placementHint)
            Text(placementHint).font(Appearance.note).foregroundStyle(Appearance.secondaryInk).lineLimit(2)
            if let clipboard = editing.paintClipboard ?? editing.preview?.placement?.clipboard, !clipboard.isEntityOnly {
                IconActionButton(
                    CommandIcon.pasteOptions.symbol, title: "Copy placement options",
                    detail: "Adjust this block copy's orientation, spacing and destination filter. Opening these options does not place a copy.",
                    disabledReason: editing.busy || editing.fileBusy
                        ? "Wait for the current operation to finish" : session == nil ? "Open this document's Paint controls to change copy options" : nil
                ) { session?.openCopyOptions() }
            }
        }.frame(height: Appearance.controlHeight)
            .accessibilityElement(children: .contain).accessibilityLabel("Paint content: " + editing.placementName).accessibilityHint(placementHint)
    }

    func copyControls(_ clipboard: BlockClipboard) -> some View {
        VStack(alignment: .leading, spacing: Appearance.grid * 2) {
            transforms
            if clipboard.entities?.isEmpty == false {
                HStack(spacing: Appearance.grid * 2) {
                    Toggle(
                        "Blocks",
                        isOn: Binding(get: { editing.preview?.placement?.blocks ?? placing.blocks }, set: { editing.setPlacement(blocks: $0) })
                    ).accessibilityLabel("Place blocks").hoverHint("Place blocks\nInclude blocks and their saved data in this copy.")
                        .disabled(reason: placing.creatures ? nil : "Keep blocks or entities enabled")
                    Toggle(
                        "Entities",
                        isOn: Binding(get: { editing.preview?.placement?.creatures ?? placing.creatures }, set: { editing.setPlacement(creatures: $0) })
                    ).accessibilityLabel("Place entities").hoverHint(
                        "Place entities\nInclude creatures, vehicles, dropped items and passengers from this copy."
                    )
                    .disabled(reason: placing.blocks ? nil : "Keep blocks or entities enabled")
                }.toggleStyle(PixelToggleStyle())
            }
            if editing.isStamping {
                HStack(spacing: Appearance.grid) {
                    Text("Spacing")
                    PixelIntegerField(
                        "Copy spacing", value: $placing.spacing, range: 1...512,
                        detail: "Distance in blocks between copies while dragging. Each click still places one copy."
                    ).frame(width: 64)
                    Text("blocks").font(Appearance.note)
                }
            }
        }.disabled(reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil)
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
        return HStack(spacing: 8) {
            HStack(spacing: 4) {
                Text("Rotate").font(Appearance.note)
                PixelPicker(title: "Rotation axis", selection: $editing.transformAxis, values: BlockAxis.allCases)
                    .hoverHint("Rotation axis\nChoose the axis for a quarter turn.")
                IconActionButton(
                    CommandIcon.rotate.symbol, title: "Rotate copy 90°", detail: "Turn the clipboard copy around the chosen axis.",
                    disabledReason: unavailable ? "This copy cannot rotate around this axis" : nil
                ) { editing.transform(mirror: false) }
            }
            HStack(spacing: 4) {
                Text("Mirror").font(Appearance.note)
                PixelPicker(title: "Mirror axis", selection: $editing.mirrorAxis, values: BlockAxis.allCases)
                    .hoverHint("Mirror axis\nChoose the axis to reflect the clipboard copy.")
                IconActionButton(CommandIcon.mirror.symbol, title: "Mirror copy", detail: "Reflect the clipboard copy around the chosen axis.") {
                    editing.transform(mirror: true)
                }
            }
        }.fixedSize(horizontal: true, vertical: false).buttonStyle(PixelButtonStyle(expands: true)).disabled(
            reason: editing.busy || editing.fileBusy ? "Wait for the current operation to finish" : nil)
    }

}

extension DocumentSession {
    func openCopyOptions() {
        guard canChangeEditorMode, let editing, !editing.brushModel.strokeActive,
            editing.preview == nil || editing.preview?.isPlacement == true,
            editing.paintClipboard != nil || availableClipboard != nil || editing.preview?.placement != nil
        else { return }
        if editing.preview == nil, !editing.isStamping { adoptClipboard() }
        if !showsScene || toolWorkspace != nil { showScene(preservingPreview: true) }
        invalidateSceneInput()
        replacementShown = false
        copyOptionsShown = true
        toolControlsShown = true
        revealSidePanels()
    }
}

struct CopyPlacementOptionsPanel: View {
    let session: DocumentSession
    let editing: EditingSession
    var maximumHeight: CGFloat = 420

    var body: some View {
        if let clipboard = editing.paintClipboard ?? editing.preview?.placement?.clipboard ?? editing.clipboard {
            PasteOptionsEditor(
                editing: editing, maximumHeight: maximumHeight,
                copyControls: AnyView(PlacementSettings(editing: editing, session: session).copyControls(clipboard))
            ) {
                session.copyOptionsShown = false
            }
        }
    }
}

private struct PaintContentThumbnail: View {
    let editing: EditingSession
    @State private var image: CGImage?
    @State private var problem: String?

    private var request: String { editing.placement.contentID.uuidString + (editing.exportMaterials?.fingerprint.base64EncodedString() ?? "") }

    var body: some View {
        CatalogThumbnail(image: image, name: editing.placementName, problem: problem)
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
