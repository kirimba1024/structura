import AppKit
import Assets
import PixelUI
import SwiftUI

package struct EntityHealthRow: View {
    fileprivate static let heartWidth: CGFloat = 14
    fileprivate static let spacing: CGFloat = 3
    private let heartSize: CGFloat?
    package let health: Double
    package let maximum: Double?
    package var compact = false
    package static func hearts(_ health: Double, maximum: Double?) -> String {
        String(format: "%g", health / 2) + (maximum.map { String(format: "/%g", $0 / 2) } ?? "")
    }
    package var body: some View {
        let hearts = String(format: "%g", health / 2)
        let points = String(format: "%g", health) + (maximum.map { String(format: " / %g", $0) } ?? "") + " HP"
        let width = heartSize ?? Self.heartWidth
        HStack(alignment: .firstTextBaseline, spacing: Self.spacing) {
            ActionIcon("heart.fill", size: heartSize, gameArtwork: true)
                .foregroundStyle(.red).frame(width: width, height: width).accessibilityHidden(true)
            Text(Self.hearts(health, maximum: maximum)).lineLimit(1)
            if !compact { Text(points).lineLimit(1) }
        }.font(Appearance.note).monospacedDigit().fixedSize(horizontal: !compact, vertical: true)
            .accessibilityElement(children: .ignore).accessibilityLabel("Health").accessibilityValue(hearts + " hearts · " + points)
            .hoverHint("Health\n" + hearts + " hearts · " + points + ". One heart equals 2 health points. Values come from this entity's saved data.")
    }
    package init(health: Double, maximum: Double?, compact: Bool = false, heartSize: CGFloat? = nil) {
        self.health = health
        self.maximum = maximum
        self.compact = compact
        self.heartSize = heartSize
    }
}

@MainActor package struct EntityStatusLayout {
    package static let nameHeight: CGFloat = 24
    package let width: CGFloat
    package let height: CGFloat
    package let rowHeight: CGFloat
    package let nameWidth: CGFloat
    package let healthWidth: CGFloat
    package let inline: Bool
    package let effects: Int
    package let equipment: Int
    package let omitted: Int
    package let detailsWidth: CGFloat
    package let state: EntityStatus.State?

    private static func textWidth(_ text: String, font: NSFont = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width) + 2
    }
    package static func preferredName(_ status: EntityStatus, presentation: EntityStatusCard.Presentation = .card) -> CGFloat {
        min(180, max(24, textWidth(status.name, font: .systemFont(ofSize: presentation.nameSize)) + 1))
    }
    private static func savedHealthWidth(_ status: EntityStatus, presentation: EntityStatusCard.Presentation) -> CGFloat {
        guard let health = status.health else { return 0 }
        let heartWidth = presentation.heartSize ?? EntityHealthRow.heartWidth
        return heartWidth + EntityHealthRow.spacing + textWidth(EntityHealthRow.hearts(health, maximum: status.maximumHealth))
    }
    private static func depthWidth(_ status: EntityStatus) -> CGFloat { status.belowSurface.map { textWidth("↓\($0)") } ?? 0 }
    private static func symbolsWidth(_ count: Int) -> CGFloat { CGFloat(count * 20 - (count > 0 ? 4 : 0)) }
    private static func detailsWidth(omitted: Int) -> CGFloat { omitted > 0 ? max(16, textWidth("+\(omitted)")) : 0 }
    private static func naturalWidth(_ status: EntityStatus, presentation: EntityStatusCard.Presentation) -> CGFloat {
        let symbols = min(3, status.effects.count) + status.equipment.count + (status.states.contains { $0.symbol != "arrow.down" } ? 1 : 0)
        let omitted = max(0, status.states.filter { $0.symbol != "arrow.down" }.count - 1) + max(0, status.effects.count - 3) + status.unpreparedEffects
        let details = detailsWidth(omitted: omitted)
        let components = 1 + (status.health == nil ? 0 : 1) + (status.belowSurface == nil ? 0 : 1) + (symbols > 0 ? 1 : 0) + (details > 0 ? 1 : 0)
        return preferredName(status, presentation: presentation) + savedHealthWidth(status, presentation: presentation)
            + depthWidth(status) + symbolsWidth(symbols) + details + CGFloat(components - 1) * 4
    }
    package static func preferredWidth(_ status: EntityStatus, presentation: EntityStatusCard.Presentation = .card) -> CGFloat {
        min(EntityStatusCard.width, naturalWidth(status, presentation: presentation))
    }
    package init(_ status: EntityStatus, width: CGFloat, presentation: EntityStatusCard.Presentation = .card) {
        self.width = max(96, width)
        state = status.states.first { $0.symbol != "arrow.down" }
        let symbols = min(3, status.effects.count) + status.equipment.count + (state == nil ? 0 : 1)
        inline = Self.naturalWidth(status, presentation: presentation) <= self.width
        let capacity = inline ? symbols : Int((self.width + 4) / 20)
        effects = min(3, status.effects.count, max(0, capacity - (state == nil ? 0 : 1) - (status.equipment.isEmpty ? 0 : 1)))
        equipment = min(status.equipment.count, max(0, capacity - (state == nil ? 0 : 1) - effects))
        let otherStates = status.states.filter { $0.symbol != "arrow.down" }.count - (state == nil ? 0 : 1)
        omitted = otherStates + status.effects.count - effects + status.unpreparedEffects + status.equipment.count - equipment
        detailsWidth = Self.detailsWidth(omitted: omitted)
        let components =
            1 + (status.health == nil ? 0 : 1) + (status.belowSurface == nil ? 0 : 1) + (inline && symbols > 0 ? 1 : 0) + (detailsWidth > 0 ? 1 : 0)
        let other = Self.depthWidth(status) + detailsWidth + CGFloat(components - 1) * 4 + (inline ? Self.symbolsWidth(symbols) : 0)
        healthWidth = min(Self.savedHealthWidth(status, presentation: presentation), max(0, self.width - other - 24))
        nameWidth = max(24, min(Self.preferredName(status, presentation: presentation), self.width - other - healthWidth))
        rowHeight = presentation == .selectedSceneCaption ? 26 : Self.nameHeight
        height = rowHeight + (inline || symbols == 0 ? 0 : 20)
    }
}

package struct EntityStatusCard: View {
    package enum Presentation: Equatable {
        case card, caption, selectedSceneCaption

        fileprivate var nameSize: CGFloat { self == .selectedSceneCaption ? 15 : Appearance.bodySize }
        fileprivate var heartSize: CGFloat? { self == .selectedSceneCaption ? 18 : nil }
    }
    private let presentation: Presentation
    package let status: EntityStatus
    package let materials: MaterialLibrary?
    package let selected: Bool
    package let availableWidth: CGFloat
    private let inspectEffect: ((EntityStatus.Effect?) -> Void)?
    private let retainTarget: ((Bool) -> Void)?
    @State private var details = false
    @State private var overDetails = false
    package static let width: CGFloat = 480
    package static func height(_ status: EntityStatus, width: CGFloat = EntityStatusCard.width) -> CGFloat { EntityStatusLayout(status, width: width).height }
    package static func width(_ status: EntityStatus, available: CGFloat, presentation: Presentation = .card) -> CGFloat {
        min(EntityStatusLayout.preferredWidth(status, presentation: presentation), max(96, available - 16))
    }

    package var body: some View {
        let layout = EntityStatusLayout(status, width: availableWidth, presentation: presentation)
        VStack(alignment: .leading, spacing: 0) {
            if presentation != .card, layout.height > layout.rowHeight { symbols(layout).frame(height: 20) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Button {
                    details.toggle()
                } label: {
                    Text(status.name).font(.system(size: presentation.nameSize)).lineLimit(1).truncationMode(.tail)
                        .frame(width: layout.nameWidth)
                }.buttonStyle(.plain)
                    .accessibilityLabel(status.name + (selected ? " · Selected entity" : " · Hovered entity"))
                    .hoverHint("Saved entity details\n" + status.detail)
                    .onHover {
                        overDetails = $0
                        retainTarget?($0 || details)
                    }
                if let health = status.health {
                    EntityHealthRow(health: health, maximum: status.maximumHealth, compact: true, heartSize: presentation.heartSize)
                        .frame(width: layout.healthWidth, alignment: .leading)
                }
                if layout.inline, layout.state != nil || layout.effects + layout.equipment > 0 { symbols(layout) }
                if let depth = status.belowSurface {
                    Text("↓\(depth)").font(Appearance.note).monospacedDigit().fixedSize()
                        .hoverHint("\(depth) block\(depth == 1 ? "" : "s") below surface").accessibilityLabel("\(depth) blocks below surface")
                }
                if layout.detailsWidth > 0 {
                    Button {
                        details = true
                    } label: {
                        Text("+\(layout.omitted)").font(Appearance.note).monospacedDigit().frame(width: layout.detailsWidth, height: 20)
                    }
                    .buttonStyle(.plain).hoverHint("Saved entity details\n" + status.detail)
                    .accessibilityLabel("Saved entity details")
                    .onHover {
                        overDetails = $0
                        retainTarget?($0 || details)
                    }
                }
            }.frame(height: layout.rowHeight)
            if presentation == .card, layout.height > layout.rowHeight { symbols(layout).frame(height: 20) }
        }.frame(width: availableWidth, height: layout.height, alignment: .leading)
            .foregroundStyle(selected ? Color.yellow : Color.white)
            .modifier(SceneOutline())
            .popover(isPresented: $details) { EntityStatusDetails(status: status, materials: materials) }
            .onChange(of: details) { _, value in retainTarget?(overDetails || value) }
            .onDisappear { retainTarget?(false) }
    }

    private func symbols(_ layout: EntityStatusLayout) -> some View {
        HStack(spacing: 4) {
            if let state = layout.state {
                ActionIcon(state.symbol, gameArtwork: true).frame(width: 16, height: 16).foregroundStyle(state.tone == .harmful ? .red : .white)
                    .hoverHint(state.name).accessibilityLabel(state.name)
            }
            ForEach(Array(status.effects.prefix(layout.effects).enumerated()), id: \.offset) { _, effect in effectIcon(effect) }
            ForEach(Array(status.equipment.prefix(layout.equipment).enumerated()), id: \.offset) { _, item in
                EntityStatusEquipmentIcon(item: item, materials: materials)
            }
        }.fixedSize()
    }

    private func effectIcon(_ effect: EntityStatus.Effect) -> some View {
        EntityStatusEffectIcon(effect: effect, materials: materials).onHover { inspectEffect?($0 ? effect : nil) }
    }

    package init(
        status: EntityStatus, materials: MaterialLibrary?, selected: Bool, availableWidth: CGFloat = EntityStatusCard.width,
        presentation: Presentation = .card, inspectEffect: ((EntityStatus.Effect?) -> Void)? = nil, retainTarget: ((Bool) -> Void)? = nil
    ) {
        self.presentation = presentation
        self.status = status
        self.materials = materials
        self.selected = selected
        self.availableWidth = availableWidth
        self.inspectEffect = inspectEffect
        self.retainTarget = retainTarget
    }
}

package struct EntityStatusEquipmentIcon: View {
    package let item: EntityStatus.Equipment
    package let materials: MaterialLibrary?
    package var body: some View {
        Group {
            if let id = item.identifier {
                ResourceIcon(id, kind: "item", materials: materials, side: 16)
            } else {
                Image(systemName: "square.dashed").frame(width: 16, height: 16)
            }
        }.hoverHint(item.detail).accessibilityLabel(item.detail)
    }
    package init(item: EntityStatus.Equipment, materials: MaterialLibrary?) {
        self.item = item
        self.materials = materials
    }
}

package struct EntityStatusEffectIcon: View {
    package let effect: EntityStatus.Effect
    package let materials: MaterialLibrary?
    package var body: some View {
        Group {
            if let id = effect.identifier {
                ResourceIcon(id, kind: "effect", materials: materials, side: 16)
            } else {
                Image(systemName: "sparkles").frame(width: 16, height: 16)
            }
        }.overlay(alignment: .bottomTrailing) {
            if let level = effect.level, level > 1 {
                Text(String(level)).font(.system(size: 8, weight: .bold)).foregroundStyle(.white).padding(.horizontal, 1).background(.black.opacity(0.8))
                    .allowsHitTesting(false)
            }
        }.hoverHint(effect.title + "\n" + effect.detail).accessibilityLabel(effect.title)
    }
    package init(effect: EntityStatus.Effect, materials: MaterialLibrary?) {
        self.effect = effect
        self.materials = materials
    }
}

package struct EntityStatusDetails: View {
    package let status: EntityStatus
    package let materials: MaterialLibrary?
    package var body: some View {
        ContentSizedScrollView(maximumHeight: 320) {
            VStack(alignment: .leading, spacing: 6) {
                Text(status.name).font(Appearance.body).fixedSize(horizontal: false, vertical: true)
                if let health = status.health { EntityHealthRow(health: health, maximum: status.maximumHealth) }
                ForEach(Array(status.states.enumerated()), id: \.offset) { _, state in Text(state.name) }
                ForEach(Array(status.effects.enumerated()), id: \.offset) { _, effect in
                    HStack(spacing: 6) {
                        EntityStatusEffectIcon(effect: effect, materials: materials)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effect.title)
                            Text(effect.detail).foregroundStyle(Appearance.secondaryInk)
                        }
                    }
                }
                ForEach(Array(status.equipment.enumerated()), id: \.offset) { _, item in
                    HStack(spacing: 6) {
                        EntityStatusEquipmentIcon(item: item, materials: materials)
                        Text(item.detail).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if status.unpreparedEffects > 0 { Text("\(status.unpreparedEffects) more saved effects. Inspect NBT for the complete list.") }
            }.font(Appearance.note).padding(8).frame(maxWidth: .infinity, alignment: .leading)
        }.frame(width: 264).background(Appearance.paper).foregroundStyle(Appearance.ink)
    }

    package init(status: EntityStatus, materials: MaterialLibrary?) {
        self.status = status
        self.materials = materials
    }
}

@MainActor package struct EntityStatusPlacement {
    package let rect: CGRect
    package let nameRect: CGRect

    package init(anchor: CGPoint, status: EntityStatus, availableWidth: CGFloat, presentation: EntityStatusCard.Presentation = .caption) {
        let width = EntityStatusCard.width(status, available: availableWidth, presentation: presentation)
        let layout = EntityStatusLayout(status, width: width, presentation: presentation)
        let x = anchor.x - layout.nameWidth / 2
        rect = CGRect(x: x, y: anchor.y - layout.height, width: width, height: layout.height)
        nameRect = CGRect(x: x, y: anchor.y - layout.rowHeight, width: layout.nameWidth, height: layout.rowHeight)
    }
}
