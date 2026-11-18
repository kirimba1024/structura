import Analysis
import Assets
import Concurrency
import DataUI
import Document
import Foundation
import Meshing
import Observation
import PixelUI
import SwiftUI
import WorldModel

@Observable @MainActor final class WikiModelSession {
    let projections = ProjectionSession(
        document: WorldDocument(world: URL(fileURLWithPath: "/in-memory/wiki")) { _ in
            throw WorldError.invalid("A Wiki model has no world columns")
        }, pool: .inventory)
    private(set) var running = false
    private(set) var message = ""
    private(set) var failure: String?
    private var request = UUID()

    func load(_ preview: WikiSchema.Preview, materials: MaterialLibrary?) async {
        let ticket = UUID()
        request = ticket
        projections.preparePreview()
        message = ""
        failure = nil
        running = false
        guard preview.presentation == .model, let resource = preview.resource else {
            message = preview.blocker ?? "This resource has no 3D model."
            return
        }
        guard let materials else {
            message = "Choose a Minecraft client for the 3D model."
            return
        }
        running = true
        defer { if request == ticket { running = false } }
        do {
            let value = try await WorkPool.inventory.runCancellable { check -> SelectionModel? in
                try check()
                guard let mesh = try InventoryItemIcon.mesh(resource.resourceID, kind: resource.kind.rawValue, materials: materials), !mesh.faces.isEmpty else {
                    return nil
                }
                guard mesh.faces.count <= 4096 else { throw WorldError.invalid("The Wiki model exceeds 4,096 faces") }
                return try SelectionModel.build(mesh, materials: materials, check: check)
            }
            guard request == ticket, !Task.isCancelled else { return }
            guard let value else {
                message = "No supported local 3D model is available for this resource."
                return
            }
            projections.showModel(value)
            reset(resource)
        } catch is CancellationError {} catch {
            guard request == ticket, !Task.isCancelled else { return }
            failure = error.localizedDescription
            message = "Unable to prepare the local model: " + error.localizedDescription
        }
    }

    static func initialOrbit(for resource: WikiSchema.Resource?) -> ModelOrbit {
        let facesForward = resource?.kind == .entity || resource?.kind == .block
        return ModelOrbit(azimuth: facesForward ? 215 : 35)
    }

    func reset(_ resource: WikiSchema.Resource?) { projections.orbit = Self.initialOrbit(for: resource) }

    func cancel() {
        request = UUID()
        running = false
        projections.preparePreview()
        projections.cancel()
    }
}

struct WikiModelPreview: View {
    let session: DocumentSession
    let preview: WikiSchema.Preview
    let materials: MaterialLibrary?
    @State private var model = WikiModelSession()
    private struct Request: Equatable {
        let resource: WikiSchema.Resource?
        let presentation: WikiSchema.Preview.Presentation
        let materials: UUID?
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if model.projections.model != nil {
                    SelectionModelView(session: session, projections: model.projections)
                } else if model.running {
                    ProgressView("Preparing 3D model…").font(Appearance.note)
                } else {
                    Text(model.message).font(Appearance.note).fixedSize(horizontal: false, vertical: true).padding(8)
                }
            }.frame(height: model.running || model.projections.model != nil ? 168 : nil).frame(maxWidth: .infinity).clipped()
                .accessibilityLabel("Interactive resource model")
                .hoverHint("3D model\nDrag to turn · scroll or pinch to zoom. The document stays unchanged.")
            ProjectionControls(
                projections: model.projections, session: session, panelWidth: Appearance.panelWidth, allowsExpansion: false, compact: true,
                initialOrbit: WikiModelSession.initialOrbit(for: preview.resource))
        }.task(id: Request(resource: preview.resource, presentation: preview.presentation, materials: materials?.identity)) {
            await model.load(preview, materials: materials)
        }.onChange(of: model.failure) { _, failure in
            if let failure { session.issues.report("Wiki model: " + failure) }
        }.onDisappear { model.cancel() }
    }
}
