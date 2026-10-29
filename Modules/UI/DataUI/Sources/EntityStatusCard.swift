import Assets
import PixelUI
import SwiftUI

struct EntityHealthRow: View {
    let health: Double
    let maximum: Double?
    var body: some View {
        let hearts = String(format: "%g",health/2)
        let points = String(format: "%g",health)+(maximum.map { String(format: " / %g",$0) } ?? "")+" HP"
        HStack(spacing: 4) {
            ActionIcon("heart.fill").foregroundStyle(.red).accessibilityHidden(true)
            Text(hearts).lineLimit(1)
            Spacer(minLength: 4)
            Text(points).foregroundStyle(Appearance.secondaryInk).lineLimit(1)
        }.font(Appearance.note).monospacedDigit()
            .accessibilityElement(children: .ignore).accessibilityLabel("Health").accessibilityValue(hearts+" hearts · "+points)
            .hoverHint("Health\n"+hearts+" hearts · "+points+". One heart equals 2 health points. Values come from this entity's saved data.")
    }
}

package struct EntityStatusCard: View {
    package let status: EntityStatus
    package let materials: MaterialLibrary?
    package let selected: Bool
    @State private var details = false
    package static let width: CGFloat = 208
    package static func height(_ status: EntityStatus) -> CGFloat {
        44+(status.states.isEmpty ? 0 : 20)+(status.health == nil ? 0 : 20)+CGFloat(min(2,status.effects.count))*20+(status.detailCount > 0 ? 32 : 0)
    }

    package var body: some View {
        VStack(alignment: .leading,spacing: 4) {
            Text(status.name).font(.system(size: 12,weight: .bold)).lineLimit(2).fixedSize(horizontal: false,vertical: true)
                .accessibilityLabel(status.name+(selected ? " · Selected entity" : " · Hovered entity"))
            if let state = status.states.first {
                stateRow(state)
            }
            if let health = status.health { EntityHealthRow(health: health,maximum: status.maximumHealth) }
            ForEach(Array(status.effects.prefix(2).enumerated()),id: \.offset) { _,effect in effectRow(effect) }
            if status.detailCount > 0 {
                if selected {
                    Button("+\(status.detailCount) details") { details = true }.buttonStyle(PixelButtonStyle())
                        .hoverHint("Saved entity details\nRead the remaining saved states and effects.")
                } else {
                    Text("+\(status.detailCount) more · Select for details").font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
                }
            }
        }.padding(6).frame(width: Self.width,alignment: .leading)
            .background(Appearance.paper.opacity(0.97)).border(selected ? Color.yellow : Color.cyan,width: 2)
            .foregroundStyle(Appearance.ink).allowsHitTesting(selected)
            .popover(isPresented: $details) {
                ScrollView {
                    VStack(alignment: .leading,spacing: 8) {
                        Text(status.name).font(Appearance.body).fixedSize(horizontal: false,vertical: true)
                        ForEach(Array(status.states.enumerated()),id: \.offset) { _,state in
                            stateRow(state)
                        }
                        ForEach(Array(status.effects.enumerated()),id: \.offset) { _,effect in
                            VStack(alignment: .leading,spacing: 2) {
                                effectRow(effect)
                                Text(effect.detail).font(.system(size: 10)).foregroundStyle(Appearance.secondaryInk)
                                    .fixedSize(horizontal: false,vertical: true)
                            }
                        }
                        if status.unpreparedEffects > 0 {
                            Text("\(status.unpreparedEffects) more saved effects. Inspect NBT for the complete list.")
                                .font(Appearance.note).fixedSize(horizontal: false,vertical: true)
                        }
                    }.padding(8).frame(maxWidth: .infinity,alignment: .leading)
                }.frame(width: 264,height: 320).background(Appearance.paper)
            }
    }

    private func effectRow(_ effect: EntityStatus.Effect) -> some View {
        HStack(spacing: 4) {
            if let id = effect.identifier { ResourceIcon(id,kind: "effect",materials: materials,side: 16) }
            else { ActionIcon("questionmark.square").frame(width: 16,height: 16) }
            Text(effect.title).font(Appearance.note).lineLimit(1)
        }.foregroundStyle(color(effect.tone)).hoverHint(effect.title+"\n"+effect.detail)
    }

    private func stateRow(_ state: EntityStatus.State) -> some View {
        HStack(spacing: 4) {
            ActionIcon(state.symbol).frame(width: 16,height: 16).accessibilityHidden(true)
            Text(state.name)
        }.font(Appearance.note).foregroundStyle(color(state.tone))
    }

    private func color(_ tone: EntityStatus.Tone) -> Color {
        switch tone {
        case .helpful: Color(red: 0.13,green: 0.38,blue: 0.19)
        case .harmful: Color(red: 0.65,green: 0.16,blue: 0.12)
        case .neutral: Appearance.ink
        }
    }

    package init(status: EntityStatus,materials: MaterialLibrary?,selected: Bool) {
        self.status = status; self.materials = materials; self.selected = selected
    }
}

@MainActor package enum EntityStatusPlacement {
    package static func frame(target: CGRect,status: EntityStatus,in bounds: CGRect,excluding: [CGRect] = []) -> CGRect? {
        let size = CGSize(width: EntityStatusCard.width,height: EntityStatusCard.height(status))
        let area = bounds.insetBy(dx: 8,dy: 8)
        guard area.width >= size.width,area.height >= size.height,!target.isNull,!target.isInfinite else { return nil }
        let points = [CGPoint(x: target.midX-size.width/2,y: target.minY-size.height-8),
            CGPoint(x: target.maxX+8,y: target.midY-size.height/2),CGPoint(x: target.midX-size.width/2,y: target.maxY+8),
            CGPoint(x: target.minX-size.width-8,y: target.midY-size.height/2),
            CGPoint(x: area.minX,y: area.minY),CGPoint(x: area.maxX-size.width,y: area.minY),
            CGPoint(x: area.minX,y: area.maxY-size.height),CGPoint(x: area.maxX-size.width,y: area.maxY-size.height)]
        return points.map { point in
            CGRect(x: min(max(area.minX,point.x),area.maxX-size.width),y: min(max(area.minY,point.y),area.maxY-size.height),width: size.width,height: size.height)
        }.first { rect in !rect.intersects(target.insetBy(dx: -4,dy: -4)) && !excluding.contains { $0.intersects(rect) } }
    }
}
