import AppKit
import Assets
import PixelUI
import SwiftUI

package struct EntityHealthRow: View {
    package let health: Double
    package let maximum: Double?
    package var compact = false
    package static func hearts(_ health: Double, maximum: Double?) -> String {
        String(format: "%g", health / 2) + (maximum.map { String(format: "/%g", $0 / 2) } ?? "")
    }
    package var body: some View {
        let hearts = String(format: "%g", health / 2)
        let points = String(format: "%g", health) + (maximum.map { String(format: " / %g", $0) } ?? "") + " HP"
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            ActionIcon("heart.fill", gameArtwork: true).foregroundStyle(.red).frame(width: 14, height: 14).accessibilityHidden(true)
            Text(Self.hearts(health, maximum: maximum)).lineLimit(1)
            if !compact { Text(points).lineLimit(1) }
        }.font(Appearance.note).monospacedDigit().fixedSize(horizontal: !compact, vertical: true)
            .accessibilityElement(children: .ignore).accessibilityLabel("Health").accessibilityValue(hearts + " hearts · " + points)
            .hoverHint("Health\n" + hearts + " hearts · " + points + ". One heart equals 2 health points. Values come from this entity's saved data.")
    }
    package init(health: Double, maximum: Double?, compact: Bool = false) {
        self.health = health
        self.maximum = maximum
        self.compact = compact
    }
}

@MainActor package struct EntityStatusLayout {
    package let width: CGFloat
    package let height: CGFloat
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
    package static func preferredName(_ status: EntityStatus) -> CGFloat {
        min(180, max(24, textWidth(status.name, font: .systemFont(ofSize: Appearance.bodySize)) + 1))
    }
    private static func savedHealthWidth(_ status: EntityStatus) -> CGFloat {
        status.health.map { 17 + textWidth(EntityHealthRow.hearts($0, maximum: status.maximumHealth)) } ?? 0
    }
    private static func depthWidth(_ status: EntityStatus) -> CGFloat { status.belowSurface.map { textWidth("↓\($0)") } ?? 0 }
    private static func symbolsWidth(_ count: Int) -> CGFloat { CGFloat(count * 20 - (count > 0 ? 4 : 0)) }
    private static func detailsWidth(omitted: Int) -> CGFloat { omitted > 0 ? max(16, textWidth("+\(omitted)")) : 0 }
    private static func naturalWidth(_ status: EntityStatus) -> CGFloat {
        let symbols = min(3, status.effects.count) + status.equipment.count + (status.states.contains { $0.symbol != "arrow.down" } ? 1 : 0)
        let omitted = max(0, status.states.filter { $0.symbol != "arrow.down" }.count - 1) + max(0, status.effects.count - 3) + status.unpreparedEffects
        let details = detailsWidth(omitted: omitted)
        let components = 1 + (status.health == nil ? 0 : 1) + (status.belowSurface == nil ? 0 : 1) + (symbols > 0 ? 1 : 0) + (details > 0 ? 1 : 0)
        return preferredName(status) + savedHealthWidth(status) + depthWidth(status) + symbolsWidth(symbols) + details + CGFloat(components - 1) * 4
    }
    package static func preferredWidth(_ status: EntityStatus) -> CGFloat { min(EntityStatusCard.width, naturalWidth(status)) }
    package static func minimumWidth(_ status: EntityStatus) -> CGFloat {
        let omitted =
            max(0, status.states.filter { $0.symbol != "arrow.down" }.count - 1) + status.effects.count + status.equipment.count + status.unpreparedEffects
        let details = detailsWidth(omitted: omitted)
        let components = 1 + (status.health == nil ? 0 : 1) + (status.belowSurface == nil ? 0 : 1) + (details > 0 ? 1 : 0)
        return preferredName(status) + savedHealthWidth(status) + depthWidth(status) + details + CGFloat(components - 1) * 4
    }

    package init(_ status: EntityStatus, width: CGFloat) {
        self.width = max(96, width)
        state = status.states.first { $0.symbol != "arrow.down" }
        let symbols = min(3, status.effects.count) + status.equipment.count + (state == nil ? 0 : 1)
        inline = Self.naturalWidth(status) <= self.width
        let capacity = inline ? symbols : Int((self.width + 4) / 20)
        effects = min(3, status.effects.count, max(0, capacity - (state == nil ? 0 : 1) - (status.equipment.isEmpty ? 0 : 1)))
        equipment = min(status.equipment.count, max(0, capacity - (state == nil ? 0 : 1) - effects))
        let otherStates = status.states.filter { $0.symbol != "arrow.down" }.count - (state == nil ? 0 : 1)
        omitted = otherStates + status.effects.count - effects + status.unpreparedEffects + status.equipment.count - equipment
        detailsWidth = Self.detailsWidth(omitted: omitted)
        let components =
            1 + (status.health == nil ? 0 : 1) + (status.belowSurface == nil ? 0 : 1) + (inline && symbols > 0 ? 1 : 0) + (detailsWidth > 0 ? 1 : 0)
        let other = Self.depthWidth(status) + detailsWidth + CGFloat(components - 1) * 4 + (inline ? Self.symbolsWidth(symbols) : 0)
        healthWidth = min(Self.savedHealthWidth(status), max(0, self.width - other - 24))
        nameWidth = max(24, min(Self.preferredName(status), self.width - other - healthWidth))
        height = inline || symbols == 0 ? 24 : 44
    }
}

package struct EntityStatusCard: View {
    package enum Presentation: Equatable { case card, scene, name }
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
    package static func width(_ status: EntityStatus, available: CGFloat) -> CGFloat {
        min(EntityStatusLayout.preferredWidth(status), max(96, available - 16))
    }

    package var body: some View {
        let layout = EntityStatusLayout(status, width: availableWidth)
        VStack(alignment: .leading, spacing: 0) {
            if presentation == .scene, !layout.inline, layout.height > 24 { symbols(layout).frame(height: 20) }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Button {
                    details.toggle()
                } label: {
                    Text(status.name).font(Appearance.body).lineLimit(1).truncationMode(.tail)
                        .frame(width: presentation == .name ? availableWidth : layout.nameWidth)
                }.buttonStyle(.plain)
                    .accessibilityLabel(status.name + (selected ? " · Selected entity" : " · Hovered entity"))
                    .hoverHint("Saved entity details\n" + status.detail)
                    .onHover {
                        overDetails = $0
                        retainTarget?($0 || details)
                    }
                if presentation != .name {
                    if let health = status.health {
                        EntityHealthRow(health: health, maximum: status.maximumHealth, compact: true).frame(width: layout.healthWidth, alignment: .leading)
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
                }
            }.frame(height: 24)
            if presentation == .card, !layout.inline, layout.height > 24 { symbols(layout).frame(height: 20) }
        }.frame(width: availableWidth, height: presentation == .name ? 24 : layout.height, alignment: .leading)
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

@MainActor package enum EntityStatusPlacement {
    package static func frame(
        target: CGRect, status: EntityStatus, in bounds: CGRect, excluding: [CGRect] = [], maximumGap: CGFloat? = nil, accessoryWidth: CGFloat = 0
    ) -> CGRect? {
        let area = bounds.insetBy(dx: 8, dy: 8)
        let preferred = EntityStatusCard.width(status, available: max(1, bounds.width - accessoryWidth))
        guard area.width >= 160, !target.isNull, !target.isInfinite else { return nil }
        let minimum = min(preferred, EntityStatusLayout.minimumWidth(status))
        let name = EntityStatusLayout(status, width: preferred).nameWidth
        let anchored = min(preferred, max(minimum, area.maxX - target.midX + name / 2 - accessoryWidth))
        var widths: [CGFloat] = []
        for width in [anchored, min(anchored, max(minimum, 240)), min(anchored, max(minimum, 176))] where !widths.contains(width) { widths.append(width) }
        for width in widths {
            let height = max(accessoryWidth > 0 ? 28 : 0, EntityStatusCard.height(status, width: width))
            let name = EntityStatusLayout(status, width: width).nameWidth
            if let frame = frame(
                target: target, size: CGSize(width: width + accessoryWidth, height: height), in: bounds, excluding: excluding, anchorX: name / 2,
                maximumGap: maximumGap)
            {
                return frame
            }
        }
        return nil
    }

    package static func frame(target: CGRect, size: CGSize, in bounds: CGRect, excluding: [CGRect] = [], anchorX: CGFloat? = nil, maximumGap: CGFloat? = nil)
        -> CGRect?
    {
        let area = bounds.insetBy(dx: 8, dy: 8)
        let width = size.width
        let height = size.height
        guard width > 0, height > 0, area.width >= width, area.height >= height, !target.isNull, !target.isInfinite else { return nil }
        let x = target.midX - (anchorX ?? width / 2)
        var points = [
            CGPoint(x: x, y: target.minY - height - 4),
            CGPoint(x: target.maxX + 6, y: target.midY - height / 2), CGPoint(x: x, y: target.maxY + 4),
            CGPoint(x: target.minX - width - 6, y: target.midY - height / 2),
        ]
        for obstacle in excluding.lazy.filter({ $0.insetBy(dx: -width, dy: -height).intersects(target) }).prefix(32) {
            points.append(CGPoint(x: x, y: obstacle.maxY + 4))
            points.append(CGPoint(x: x, y: obstacle.minY - height - 4))
            points.append(CGPoint(x: obstacle.maxX + 4, y: target.midY - height / 2))
            points.append(CGPoint(x: obstacle.minX - width - 4, y: target.midY - height / 2))
        }
        for point in points {
            let rect = CGRect(
                x: min(max(area.minX, point.x), area.maxX - width), y: min(max(area.minY, point.y), area.maxY - height), width: width, height: height)
            if let maximumGap {
                let name = CGRect(x: rect.minX, y: rect.minY, width: min(width, anchorX.map { $0 * 2 } ?? width), height: height)
                let dx = max(0, target.minX - name.maxX, name.minX - target.maxX)
                let dy = max(0, target.minY - name.maxY, name.minY - target.maxY)
                if hypot(dx, dy) > maximumGap { continue }
            }
            if !rect.intersects(target.insetBy(dx: -2, dy: -2)), !excluding.contains(where: { $0.intersects(rect) }) { return rect }
        }
        return nil
    }
}
