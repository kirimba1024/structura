import Analysis
import Assets
import Concurrency
import Foundation
import Meshing
import Minecraft
import Observation
import PixelUI
import SwiftUI
import WorldModel

@Observable @MainActor final class WikiModelSession {
    let presentation = ModelPresentation()
    private(set) var running: Bool {
        get { presentation.running }
        set { presentation.running = newValue }
    }
    private(set) var message = ""
    private(set) var failure: String?
    private var request = UUID()

    func load(_ preview: WikiSchema.Preview, materials: MaterialLibrary?) async {
        let ticket = UUID()
        request = ticket
        presentation.clear()
        message = ""
        failure = nil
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
                try ResourcePreview.model(
                    resource.resourceID, kind: resource.kind.rawValue, materials: materials, dataVersion: MinecraftTarget.dataVersion, check: check)
            }
            guard request == ticket, !Task.isCancelled else { return }
            guard let value else {
                message = "No supported local 3D model is available for this resource."
                return
            }
            presentation.mode = .model
            presentation.publish(value)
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

    func reset(_ resource: WikiSchema.Resource?) { presentation.orbit = Self.initialOrbit(for: resource) }

    func cancel() {
        request = UUID()
        presentation.clear()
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
                if model.presentation.model != nil {
                    SelectionModelView(session: session, presentation: model.presentation)
                } else if model.running {
                    ProgressView("Preparing 3D model…").font(Appearance.note)
                } else {
                    Text(model.message).font(Appearance.note).fixedSize(horizontal: false, vertical: true).padding(8)
                }
            }.frame(height: model.running || model.presentation.model != nil ? 168 : nil).frame(maxWidth: .infinity).clipped()
                .accessibilityLabel("Interactive resource model")
                .hoverHint("3D model\nDrag to turn · scroll or pinch to zoom. The document stays unchanged.")
            ModelControls(presentation: model.presentation, initialOrbit: WikiModelSession.initialOrbit(for: preview.resource))
        }.task(id: Request(resource: preview.resource, presentation: preview.presentation, materials: materials?.identity)) {
            await model.load(preview, materials: materials)
        }.onChange(of: model.failure) { _, failure in
            if let failure { session.issues.report("Wiki model: " + failure) }
        }.onDisappear { model.cancel() }
    }
}
