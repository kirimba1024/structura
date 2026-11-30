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
            if (editing.preview?.placement?.isEntityOnly ?? editing.placement.stamp?.isEntityOnly) == false {
                IconActionButton(
                    CommandIcon.pasteOptions.symbol, title: "Paste options",
                    detail: "Adjust this block copy's orientation, spacing and destination filter. Opening these options does not place a copy.",
                    disabledReason: editing.busy || editing.fileBusy
                        ? "Wait for the current operation to finish" : session == nil ? "Open this document's Paint controls to change Paste options" : nil
                ) { session?.openPasteOptions() }
            }
        }.frame(height: Appearance.controlHeight)
            .accessibilityElement(children: .contain).accessibilityLabel("Paint content: " + editing.placementName).accessibilityHint(placementHint)
    }

    private var placementHint: String {
        let immediate = editing.brushModel.applyImmediately
        if editing.preview?.isPlacement == true {
            if placing.followsCursor { return immediate ? "Click to place" : "Click to pin the position" }
            return immediate ? "Adjust, then place" : "Pinned · Adjust, then Apply"
        }
        return immediate ? "Click or drag to place copies" : "Click to pin a copy"
    }

}

extension DocumentSession {
    func openPasteOptions(for source: PasteOptionsSource = .placement) {
        if pasteOptionsShown, pasteOptionsSource == source {
            pasteOptionsShown = false
            return
        }
        guard canChangeEditorMode, let editing, !editing.brushModel.strokeActive,
            editing.preview == nil || editing.preview?.placement?.source == nil && editing.preview?.isPlacement == true
        else { return }
        if source == .clipboard { adoptClipboard() }
        guard editing.pasteOptionsClipboard(for: source) != nil else { return }
        if !showsScene || toolWorkspace != nil { showScene(preservingPreview: true) }
        invalidateSceneInput()
        replacementShown = false
        pasteOptionsSource = source
        pasteOptionsID = UUID()
        pasteOptionsShown = true
        toolControlsShown = true
        revealSidePanels()
    }
}

struct PasteOptionsPanel: View {
    let session: DocumentSession
    let editing: EditingSession
    var maximumHeight: CGFloat = 420

    var body: some View {
        let id = session.pasteOptionsID
        let source = session.pasteOptionsSource
        let clipboard = session.application.clipboard?.id
        let navigation = session.workspaceRevision
        PasteOptionsEditor(
            editing: editing, source: source, maximumHeight: maximumHeight,
            accept: {
                session.editing === editing && session.pasteOptionsShown && session.pasteOptionsID == id
                    && session.workspaceRevision == navigation
                    && (source != .clipboard || session.application.clipboard?.id == clipboard)
            }
        ) {
            session.pasteOptionsShown = false
        }
        .id(id)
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
