import Assets
import CoreGraphics
import DataUI
import Inspection
import Meshing
import PixelUI
import SwiftUI

struct TargetMiniInspector: View {
    @Bindable var session: DocumentSession
    let inspection: SceneInspection
    @Bindable var preview: CursorPreview
    static let width = WorkspaceSelectionLayout.hudWidth
    static let modelSide: CGFloat = 80
    static let maximumHeight = modelSide + 40

    var body: some View {
        if session.cursorMode, !session.maps.shown {
            if let effect = inspection.highlightedEffect {
                effectContent(effect)
            } else if !inspection.name.isEmpty {
                TargetInspectorContent(
                    name: inspection.name,
                    image: !preview.running && preview.message.isEmpty
                        && (preview.model != nil || inspection.entity.map { EntityEffect.supports($0.id) } == true) ? preview.image : nil,
                    status: inspection.entity.map { session.preparedEntityStatus($0) }, facts: inspection.facts,
                    materials: session.editing?.exportMaterials, preparing: preview.running, message: preview.message,
                    model: preview.model != nil && !preview.running && preview.message.isEmpty
                        ? AnyView(TargetModelView(session: session, preview: preview).id(preview.modelID).allowsHitTesting(false)) : nil,
                    retainTarget: { inspection.presentingDetails = $0 }, showsPortrait: !duplicatesSelectionPortrait)
            } else if !inspection.label.isEmpty {
                Text(inspection.label).font(Appearance.note).lineLimit(3).multilineTextAlignment(.center)
                    .padding(6).frame(width: Self.width).modifier(SceneReadoutAppearance())
                    .hoverHint(inspection.label).accessibilityLabel(inspection.label).accessibilityIdentifier("inspectionStatus")
                    .allowsHitTesting(false)
            }
        }
    }

    var duplicatesSelectionPortrait: Bool {
        guard session.sidePanelsShown, session.showsScene, !session.maps.shown, !session.atlasShown, let editing = session.editing,
            editing.preview == nil, !editing.isStamping,
            editing.projections.shown, editing.projections.model != nil, !editing.projections.running, editing.projections.failure == nil
        else { return false }
        if let entity = inspection.entity {
            return entity == editing.selectedEntity || entity == session.scenePlayer.selectedEntity
        }
        return inspection.block != nil && editing.selectedEntity == nil && session.scenePlayer.selected == nil
            && editing.selection?.volume == 1 && editing.selection?.lower == inspection.block
    }

    private func effectContent(_ effect: EntityStatus.Effect) -> some View {
        HStack(spacing: 8) {
            if let id = effect.identifier {
                ResourceIcon(id, kind: "effect", materials: session.editing?.exportMaterials, side: 24)
            } else {
                Image(systemName: "sparkles").frame(width: 16, height: 16)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(effect.title).fontWeight(.bold).lineLimit(1)
                Text(effect.duration.map { $0 == -1 ? "Infinite saved duration" : "Saved · \($0) ticks" } ?? "Saved duration unavailable").lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(Appearance.note).padding(6).frame(width: Self.width, alignment: .leading)
            .modifier(SceneReadoutAppearance())
            .hoverHint(effect.title + "\n" + effect.detail)
    }
}

struct TargetInspectorContent: View {
    let name: String
    let image: CGImage?
    let status: EntityStatus?
    let facts: [ResourceKnowledge.Fact]
    let materials: MaterialLibrary?
    var preparing = false
    var message = ""
    var model: AnyView?
    var retainTarget: ((Bool) -> Void)?
    var showsPortrait = true
    @State private var details = false
    @State private var overDetails = false

    var body: some View {
        VStack(alignment: .center, spacing: 4) {
            Group {
                if let status {
                    EntityStatusCard(
                        status: status, materials: materials, selected: false,
                        availableWidth: EntityStatusCard.width(status, available: TargetMiniInspector.width + 4), retainTarget: retainTarget)
                } else {
                    Button {
                        details.toggle()
                    } label: {
                        Text(name).font(Appearance.note).fontWeight(.bold).lineLimit(1).minimumScaleFactor(0.7)
                    }.buttonStyle(.plain).accessibilityLabel("Target details")
                        .hoverHint(name + "\nRead the complete target properties and details.")
                        .onHover {
                            overDetails = $0
                            retainTarget?($0 || details)
                        }
                        .modifier(SceneReadoutAppearance())
                }
            }.frame(maxWidth: .infinity, minHeight: 24, alignment: .center)
            if showsPortrait, let model {
                model.frame(width: TargetMiniInspector.modelSide, height: TargetMiniInspector.modelSide).background {
                    Circle().fill(HUDSurface.fill)
                        .mask(
                            RadialGradient(
                                stops: [.init(color: .white, location: 0.82), .init(color: .clear, location: 1)],
                                center: .center, startRadius: 0, endRadius: TargetMiniInspector.modelSide / 2)
                        )
                        .allowsHitTesting(false).accessibilityHidden(true)
                }.accessibilityLabel("Rotating target model")
            } else if showsPortrait, let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit()
                    .frame(width: TargetMiniInspector.modelSide, height: TargetMiniInspector.modelSide).accessibilityLabel("Target icon")
            } else if showsPortrait, preparing {
                ProgressView().controlSize(.mini).frame(width: TargetMiniInspector.modelSide, height: TargetMiniInspector.modelSide)
                    .accessibilityLabel("Preparing target model")
            }
        }.padding(6).frame(width: TargetMiniInspector.width, alignment: .center).fixedSize(horizontal: false, vertical: true)
            .popover(isPresented: $details) {
                if let status {
                    EntityStatusDetails(status: status, materials: materials)
                } else {
                    ContentSizedScrollView(maximumHeight: 320) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(name).font(Appearance.body)
                            ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in Text(fact.title.capitalized + " · " + fact.text) }
                            if !message.isEmpty { Text(message).foregroundStyle(.red) }
                        }.font(Appearance.note).padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(width: 264).background(Appearance.paper)
                }
            }
            .onChange(of: details) { _, value in retainTarget?(overDetails || value) }
            .onDisappear { retainTarget?(false) }
    }

}
