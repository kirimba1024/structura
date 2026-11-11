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
    static let maximumHeight: CGFloat = 72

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
                    retainTarget: { inspection.presentingDetails = $0 })
            } else if !inspection.label.isEmpty {
                Text(inspection.label).font(Appearance.note).lineLimit(3).multilineTextAlignment(.center)
                    .padding(6).frame(width: Self.width).modifier(SceneReadoutAppearance())
                    .hoverHint(inspection.label).accessibilityLabel(inspection.label).accessibilityIdentifier("inspectionStatus")
                    .allowsHitTesting(false)
            }
        }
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
    @State private var details = false
    @State private var overDetails = false

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Button {
                    details.toggle()
                } label: {
                    Text(status?.name ?? name).font(Appearance.note).fontWeight(.bold).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).accessibilityLabel("Target details")
                    .hoverHint((status?.name ?? name) + "\nRead the complete target properties and details.")
                    .onHover {
                        overDetails = $0
                        retainTarget?($0 || details)
                    }
                if let status { entityFacts(status) }
            }.font(Appearance.note).frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SceneReadoutAppearance())
            if let model {
                model.frame(width: 52, height: 52).background {
                    Circle().fill(HUDSurface.fill)
                        .mask(
                            RadialGradient(
                                stops: [.init(color: .white, location: 0.82), .init(color: .clear, location: 1)],
                                center: .center, startRadius: 0, endRadius: 26)
                        )
                        .allowsHitTesting(false).accessibilityHidden(true)
                }.accessibilityLabel("Rotating target model")
            } else if let image {
                Image(decorative: image, scale: 1).resizable().interpolation(.none).scaledToFit().frame(width: 52, height: 52).accessibilityLabel("Target icon")
            } else if preparing {
                ProgressView().controlSize(.mini).frame(width: 52, height: 52).accessibilityLabel("Preparing target model")
            }
        }.padding(6).frame(width: TargetMiniInspector.width, alignment: .leading).fixedSize(horizontal: false, vertical: true)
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

    @ViewBuilder private func entityFacts(_ status: EntityStatus) -> some View {
        let equipmentCount = model != nil || image != nil || preparing ? 1 : 3
        if status.health != nil || status.belowSurface != nil {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    if let health = status.health { EntityHealthRow(health: health, maximum: status.maximumHealth, compact: true) }
                    depth(status)
                }
                HStack(spacing: 6) {
                    if let health = status.health { EntityHealthRow(health: health, maximum: nil, compact: true) }
                    depth(status)
                }
                HStack(spacing: 4) {
                    Text(status.health.map { String(format: "%g HP", $0) } ?? "").lineLimit(1)
                    depth(status)
                }
            }
        } else if let fact = facts.first {
            Text(fact.title + " · " + fact.text).lineLimit(1)
        }
        if !status.effects.isEmpty || !status.equipment.isEmpty {
            HStack(spacing: 4) {
                if let state = status.states.first(where: { $0.tone == .harmful }) {
                    ActionIcon(state.symbol, gameArtwork: true).frame(width: 16, height: 16).hoverHint(state.name)
                }
                ForEach(Array(status.effects.prefix(2).enumerated()), id: \.offset) { _, effect in EntityStatusEffectIcon(effect: effect, materials: materials)
                }
                ForEach(Array(status.equipment.prefix(equipmentCount).enumerated()), id: \.offset) { _, item in
                    EntityStatusEquipmentIcon(item: item, materials: materials)
                }
                if status.effects.count > 2 || status.equipment.count > equipmentCount || status.unpreparedEffects > 0 { Text("…") }
            }
        } else if let state = status.states.first(where: { $0.symbol != "arrow.down" }) {
            Text(state.name).lineLimit(1)
        } else if let fact = facts.dropFirst().first {
            Text(fact.title + " · " + fact.text).lineLimit(1)
        }
    }

    @ViewBuilder private func depth(_ status: EntityStatus) -> some View {
        if let depth = status.belowSurface {
            Text("↓\(depth)").monospacedDigit().fixedSize().hoverHint("\(depth) block\(depth == 1 ? "" : "s") below surface")
        }
    }
}
